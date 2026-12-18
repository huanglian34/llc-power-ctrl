#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
FastAPI + WebSocket 本地后端服务，托管前端静态资源与设备控制 API
"""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import PlainTextResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from .transport import PowerController

BASE_DIR = Path(__file__).resolve().parent.parent
FRONTEND_DIST = BASE_DIR / "frontend" / "dist"
CONFIG_PATH = BASE_DIR / "config.json"

controller = PowerController(CONFIG_PATH)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    controller.attach_loop(asyncio.get_running_loop())
    try:
        yield
    finally:
        await controller.shutdown()


app = FastAPI(title="LLC Power Host API", version="2.0.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ======================== Pydantic 请求体 ========================


class ConnectReq(BaseModel):
    mode: str
    target: str
    baudrate: int = 115200


class PowerReq(BaseModel):
    on: bool


class ViReq(BaseModel):
    vout: float | None = None
    iout: float | None = None


class DacReq(BaseModel):
    cv: float | None = None
    cc: float | None = None


class FanReq(BaseModel):
    manual: bool
    duty: int = 50


class ActionReq(BaseModel):
    action: int


class StreamReq(BaseModel):
    interval_ms: int


class ParamSetReq(BaseModel):
    param_id: int
    value: int


class CustomCmdReq(BaseModel):
    mode: str
    text: str
    append_crlf: bool = True


class ClearLogReq(BaseModel):
    target: str = "main"


class SlotsReq(BaseModel):
    slots: list[dict[str, str]]


class MtuReq(BaseModel):
    target_mtu: int | None = None


class SweepReq(BaseModel):
    channel: str = "cv"
    start_v: float = 0.10
    stop_v: float = 2.40
    step_v: float = 0.10
    settle_ms: int = 260
    samples_per_point: int = 3
    threshold_mv: float = 5.0


# ======================== REST API ========================


@app.get("/api/state")
async def get_state() -> dict[str, Any]:
    return controller.get_snapshot()


@app.get("/api/ports")
async def list_ports() -> dict[str, Any]:
    return {"ports": controller.list_serial_ports()}


@app.post("/api/ble/scan")
async def scan_ble(timeout: float = 3.0) -> dict[str, Any]:
    try:
        devices = await controller.scan_ble(timeout=max(1.0, min(10.0, timeout)))
        return {"devices": devices}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/ble/mtu")
async def get_ble_mtu() -> dict[str, Any]:
    try:
        return await controller.read_ble_mtu()
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/ble/mtu")
async def negotiate_ble_mtu(req: MtuReq) -> dict[str, Any]:
    try:
        return await controller.negotiate_ble_mtu(req.target_mtu)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/connect")
async def connect(req: ConnectReq) -> dict[str, Any]:
    try:
        return await controller.connect(req.mode, req.target, req.baudrate)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/disconnect")
async def disconnect() -> dict[str, Any]:
    await controller.disconnect()
    return {"connected": False}


@app.post("/api/cmd/telemetry")
async def cmd_telemetry() -> dict[str, Any]:
    try:
        await controller.query_telemetry()
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/power")
async def cmd_power(req: PowerReq) -> dict[str, Any]:
    try:
        await controller.set_power(req.on)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/vi")
async def cmd_vi(req: ViReq) -> dict[str, Any]:
    try:
        await controller.set_vi(req.vout, req.iout)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/dac")
async def cmd_dac(req: DacReq) -> dict[str, Any]:
    try:
        await controller.set_dac(req.cv, req.cc)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/fan")
async def cmd_fan(req: FanReq) -> dict[str, Any]:
    try:
        await controller.set_fan(req.manual, req.duty)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/action")
async def cmd_action(req: ActionReq) -> dict[str, Any]:
    try:
        await controller.sys_action(req.action)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/stream")
async def cmd_stream(req: StreamReq) -> dict[str, Any]:
    try:
        await controller.set_stream(req.interval_ms)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/cmd/param/{param_id}")
async def cmd_param_get(param_id: int) -> dict[str, Any]:
    try:
        await controller.param_get(param_id)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/param")
async def cmd_param_set(req: ParamSetReq) -> dict[str, Any]:
    try:
        await controller.param_set(req.param_id, req.value)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/cmd/custom")
async def cmd_custom(req: CustomCmdReq) -> dict[str, Any]:
    try:
        await controller.send_custom(req.mode, req.text, req.append_crlf)
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/custom-slots")
async def get_custom_slots() -> dict[str, Any]:
    return {"slots": controller.custom_slots}


@app.put("/api/custom-slots")
async def put_custom_slots(req: SlotsReq) -> dict[str, Any]:
    return {"slots": controller.save_custom_slots(req.slots)}


@app.post("/api/history/clear")
async def clear_history() -> dict[str, Any]:
    controller.clear_history()
    return {"ok": True}


@app.get("/api/history/export")
async def export_history() -> PlainTextResponse:
    csv_text = controller.export_history_csv()
    return PlainTextResponse(
        content=csv_text,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="llc_telemetry.csv"'},
    )


@app.post("/api/logs/clear")
async def clear_logs(req: ClearLogReq) -> dict[str, Any]:
    controller.clear_logs(req.target)
    return {"ok": True}


@app.post("/api/sweep/start")
async def sweep_start(req: SweepReq) -> dict[str, Any]:
    try:
        return await controller.start_sweep(
            channel=req.channel,
            start_v=req.start_v,
            stop_v=req.stop_v,
            step_v=req.step_v,
            settle_ms=req.settle_ms,
            samples_per_point=req.samples_per_point,
            threshold_mv=req.threshold_mv,
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/sweep/stop")
async def sweep_stop() -> dict[str, Any]:
    return await controller.stop_sweep()


@app.get("/api/sweep/export")
async def sweep_export() -> PlainTextResponse:
    csv_text = controller.export_sweep_csv()
    return PlainTextResponse(
        content=csv_text,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="dac_adc_sweep.csv"'},
    )


# ======================== WebSocket 实时推送 ========================


@app.websocket("/ws")
async def websocket_endpoint(ws: WebSocket) -> None:
    await ws.accept()
    q = controller.subscribe()
    try:
        await ws.send_json({"event": "snapshot", "data": controller.get_snapshot()})
        while True:
            msg = await q.get()
            await ws.send_json(msg)
    except WebSocketDisconnect:
        pass
    except Exception:
        pass
    finally:
        controller.unsubscribe(q)


# ======================== 挂载编译后的前端 ========================


_frontend_mounted = False


def mount_frontend() -> None:
    global _frontend_mounted
    if not _frontend_mounted and FRONTEND_DIST.is_dir():
        app.mount("/", StaticFiles(directory=str(FRONTEND_DIST), html=True), name="frontend")
        _frontend_mounted = True


mount_frontend()
