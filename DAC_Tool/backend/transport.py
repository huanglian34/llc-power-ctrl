#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
统一串口 + BLE 蓝牙通信管理器与状态/日志/历史广播中心
"""

from __future__ import annotations

import asyncio
import csv
import datetime
import io
import json
import struct
import threading
import time
from collections import deque
from pathlib import Path
from typing import Any

import serial
import serial.tools.list_ports

try:
    from bleak import BleakClient, BleakScanner

    BLE_AVAILABLE = True
except ImportError:
    BleakClient = None
    BleakScanner = None
    BLE_AVAILABLE = False

from .protocol import (
    CH9141_NOTIFY_UUID,
    CH9141_WRITE_UUID,
    CMD_GET_TELEMETRY,
    CMD_PARAM_GET,
    CMD_PARAM_SET,
    CMD_RESP_ACK,
    CMD_RESP_ADC_RAW,
    CMD_RESP_DEVICE_INFO,
    CMD_RESP_PARAM,
    CMD_RESP_TELEMETRY,
    CMD_SET_DAC_RAW,
    CMD_SET_FAN,
    CMD_SET_POWER,
    CMD_SET_STREAM,
    CMD_SET_VI_TARGET,
    CMD_SYS_ACTION,
    DEFAULT_CUSTOM_CMDS,
    ERR_NAMES,
    MAX_PAYLOAD,
    PARAMS,
    SYS_ACT_GET_INFO,
    FrameParser,
    pack_frame,
    parse_adc_raw,
    parse_device_info,
    parse_telemetry,
)


def _now_ts() -> str:
    return datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3]


class PowerController:
    def __init__(self, config_path: Path) -> None:
        self._config_path = config_path
        self._loop: asyncio.AbstractEventLoop | None = None

        # Transport state
        self.mode: str = "serial"  # "serial" | "ble"
        self.connected: bool = False
        self.target: str = ""
        self._ser: serial.Serial | None = None
        self._ser_stop = threading.Event()
        self._ser_thread: threading.Thread | None = None

        self._ble_client: Any = None
        self._ble_notify_uuid: str | None = None
        self._ble_write_uuid: str | None = None
        self._ble_write_with_resp: bool = False
        self._ble_lock = asyncio.Lock()

        self.parser = FrameParser()

        # Stats
        self.tx_count = 0
        self.rx_count = 0
        self.tx_bytes = 0
        self.rx_bytes = 0

        # Live telemetry & device info
        self.device_info: dict[str, Any] = {
            "proto_ver": "--",
            "fw_ver": "--",
            "vout_min_v": 39.27,
            "vout_max_v": 62.00,
            "iout_max_a": 25.00,
            "dcv_mv": 0,
            "dcc_mv": 0,
            "izero": 0,
        }
        self.telemetry: dict[str, Any] = {
            "vout": None,
            "iout": None,
            "power": None,
            "dac_cv": None,
            "dac_cc": None,
            "ta": None,
            "tb": None,
            "state_code": 0,
            "state": "STANDBY",
            "cc_mode": False,
            "fan_manual": False,
            "fan": None,
            "faults": [],
            "flags": 0,
        }
        self.adc_raw: dict[str, int | None] = {
            "vout": None,
            "dac_cv": None,
            "iout": None,
            "dac_cc": None,
            "temp_a": None,
            "temp_b": None,
        }
        self.param_values: dict[int, int] = {p["id"]: p["default"] for p in PARAMS}

        # Buffers
        self.history: deque[dict[str, Any]] = deque(maxlen=3600)
        self.logs: deque[dict[str, Any]] = deque(maxlen=400)
        self.raw_logs: deque[dict[str, Any]] = deque(maxlen=400)
        self.custom_slots: list[dict[str, str]] = self._load_custom_slots()

        # WebSocket subscribers
        self._subscribers: set[asyncio.Queue[dict[str, Any]]] = set()

    def attach_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self._loop = loop

    # ======================== 配置持久化 ========================

    def _load_custom_slots(self) -> list[dict[str, str]]:
        try:
            if self._config_path.is_file():
                data = json.loads(self._config_path.read_text(encoding="utf-8"))
                slots = data.get("custom_slots")
                if isinstance(slots, list) and slots:
                    return [
                        {
                            "name": str(s.get("name", "")),
                            "mode": str(s.get("mode", "FRAME")),
                            "data": str(s.get("data", "")),
                        }
                        for s in slots
                    ]
        except Exception:
            pass
        return [dict(item) for item in DEFAULT_CUSTOM_CMDS]

    def save_custom_slots(self, slots: list[dict[str, str]]) -> list[dict[str, str]]:
        cleaned = [
            {
                "name": str(s.get("name", "")).strip() or "未命名命令",
                "mode": str(s.get("mode", "FRAME")).upper()
                if str(s.get("mode", "FRAME")).upper() in ("FRAME", "HEX", "ASCII")
                else "FRAME",
                "data": str(s.get("data", "")),
            }
            for s in slots
        ]
        self.custom_slots = cleaned
        try:
            payload = {"custom_slots": cleaned}
            self._config_path.write_text(
                json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8"
            )
        except Exception:
            pass
        return self.custom_slots

    # ======================== Pub/Sub 广播 ========================

    def subscribe(self) -> asyncio.Queue[dict[str, Any]]:
        q: asyncio.Queue[dict[str, Any]] = asyncio.Queue(maxsize=256)
        self._subscribers.add(q)
        return q

    def unsubscribe(self, q: asyncio.Queue[dict[str, Any]]) -> None:
        self._subscribers.discard(q)

    def _emit(self, event: str, data: Any) -> None:
        msg = {"event": event, "data": data}
        dead: list[asyncio.Queue[dict[str, Any]]] = []
        for q in self._subscribers:
            try:
                q.put_nowait(msg)
            except asyncio.QueueFull:
                try:
                    q.get_nowait()
                    q.put_nowait(msg)
                except Exception:
                    dead.append(q)
        for q in dead:
            self._subscribers.discard(q)

    def _emit_stats(self) -> None:
        self._emit(
            "stats",
            {
                "tx_count": self.tx_count,
                "rx_count": self.rx_count,
                "tx_bytes": self.tx_bytes,
                "rx_bytes": self.rx_bytes,
                "crc_errors": self.parser.crc_errors,
            },
        )

    def _emit_status(self) -> None:
        self._emit(
            "status",
            {
                "connected": self.connected,
                "mode": self.mode,
                "target": self.target,
                "ble_available": BLE_AVAILABLE,
            },
        )

    def _log(self, msg: str, level: str = "info") -> None:
        entry = {"ts": _now_ts(), "msg": msg, "level": level}
        self.logs.append(entry)
        self._emit("log", entry)

    def _raw_log(self, direction: str, raw: bytes) -> None:
        hex_s = raw.hex(" ").upper()
        asc_s = "".join(chr(b) if 32 <= b <= 126 else "." for b in raw)
        entry = {
            "ts": _now_ts(),
            "dir": direction,
            "len": len(raw),
            "hex": hex_s,
            "ascii": asc_s,
        }
        self.raw_logs.append(entry)
        self._emit("raw", entry)

    def get_snapshot(self) -> dict[str, Any]:
        return {
            "status": {
                "connected": self.connected,
                "mode": self.mode,
                "target": self.target,
                "ble_available": BLE_AVAILABLE,
            },
            "device_info": self.device_info,
            "telemetry": self.telemetry,
            "adc_raw": self.adc_raw,
            "params": PARAMS,
            "param_values": self.param_values,
            "stats": {
                "tx_count": self.tx_count,
                "rx_count": self.rx_count,
                "tx_bytes": self.tx_bytes,
                "rx_bytes": self.rx_bytes,
                "crc_errors": self.parser.crc_errors,
            },
            "history": list(self.history)[-300:],
            "logs": list(self.logs)[-120:],
            "raw_logs": list(self.raw_logs)[-120:],
            "custom_slots": self.custom_slots,
        }

    # ======================== 端口与 BLE 扫描 ========================

    def list_serial_ports(self) -> list[dict[str, str]]:
        return [
            {
                "device": p.device,
                "description": p.description or p.device,
                "label": f"{p.device} - {p.description}",
            }
            for p in serial.tools.list_ports.comports()
        ]

    async def scan_ble(self, timeout: float = 3.0) -> list[dict[str, Any]]:
        if not BLE_AVAILABLE or BleakScanner is None:
            raise RuntimeError("当前环境未安装 bleak，无法扫描 BLE 设备")
        self._log(f"正在扫描周围 BLE 蓝牙设备 ({timeout:.0f}秒)...", "info")
        devices = await BleakScanner.discover(timeout=timeout, return_adv=True)
        items: list[dict[str, Any]] = []
        for dev, adv in devices.values():
            name = (dev.name or (adv.local_name if adv else None) or "Unknown").strip()
            rssi = adv.rssi if adv and adv.rssi is not None else -100
            items.append(
                {
                    "name": name,
                    "address": dev.address,
                    "rssi": rssi,
                    "label": f"{name} [{dev.address}] ({rssi}dBm)",
                }
            )

        def sort_key(it: dict[str, Any]) -> tuple[int, int]:
            upper = str(it["name"]).upper()
            prio = 0 if any(k in upper for k in ("CH9141", "LLC", "POWER", "BLE")) else 1
            return (prio, -int(it["rssi"]))

        items.sort(key=sort_key)
        self._log(f"BLE 扫描完成，发现 {len(items)} 个设备", "ok")
        return items

    # ======================== 连接与断开 ========================

    async def connect(self, mode: str, target: str, baudrate: int = 115200) -> dict[str, Any]:
        await self.disconnect(silent=True)
        self.parser.reset()
        self.mode = mode

        if mode == "serial":
            dev = target.split(" - ", 1)[0].strip()
            try:
                self._ser = serial.Serial(dev, baudrate=baudrate, timeout=0.05)
            except Exception as exc:
                self._log(f"串口打开失败: {exc}", "err")
                raise RuntimeError(f"串口打开失败: {exc}") from exc

            self._ser_stop.clear()
            self._ser_thread = threading.Thread(target=self._serial_rx_worker, daemon=True)
            self._ser_thread.start()
            self.connected = True
            self.target = dev
            self._emit_status()
            self._log(f"已打开串口 {dev} @ {baudrate}", "ok")

            await self.send_cmd(CMD_SET_STREAM, struct.pack("<H", 250))
            await self.send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO]))
            return {"connected": True, "mode": mode, "target": dev}

        if mode == "ble":
            if not BLE_AVAILABLE or BleakClient is None:
                raise RuntimeError("当前环境未安装 bleak")
            address = target.strip()
            self._log(f"正在连接 BLE 设备 {address} ...", "info")

            def on_disc(_client: Any) -> None:
                if self._loop and self._loop.is_running():
                    self._loop.call_soon_threadsafe(self._handle_ble_disconnected, address)

            client = BleakClient(address, disconnected_callback=on_disc, timeout=8.0)
            try:
                await client.connect()
                notify_uuid: str | None = None
                write_uuid: str | None = None
                write_with_resp = False
                fallback_notify: str | None = None
                fallback_write: tuple[str, bool] | None = None

                for svc in client.services:
                    for ch in svc.characteristics:
                        u = ch.uuid.lower()
                        props = set(ch.properties)
                        if u == CH9141_NOTIFY_UUID and "notify" in props:
                            notify_uuid = ch.uuid
                        elif u == CH9141_WRITE_UUID and (
                            "write" in props or "write-without-response" in props
                        ):
                            write_uuid = ch.uuid
                            write_with_resp = "write-without-response" not in props
                        else:
                            if fallback_notify is None and "notify" in props:
                                fallback_notify = ch.uuid
                            if fallback_write is None and (
                                "write" in props or "write-without-response" in props
                            ):
                                fallback_write = (ch.uuid, "write-without-response" not in props)

                if notify_uuid is None:
                    notify_uuid = fallback_notify
                if write_uuid is None and fallback_write is not None:
                    write_uuid, write_with_resp = fallback_write

                if notify_uuid is None or write_uuid is None:
                    await client.disconnect()
                    raise RuntimeError("未找到可用的 BLE Notify/Write 透传特征")

                def on_notify(_sender: Any, data: bytearray) -> None:
                    if self._loop and self._loop.is_running():
                        self._loop.call_soon_threadsafe(self._on_raw_rx, bytes(data))

                await client.start_notify(notify_uuid, on_notify)

                self._ble_client = client
                self._ble_notify_uuid = notify_uuid
                self._ble_write_uuid = write_uuid
                self._ble_write_with_resp = write_with_resp
                self.connected = True
                self.target = address
                self._emit_status()
                self._log(
                    f"BLE 连接成功! Notify={notify_uuid[-12:]} Write={write_uuid[-12:]}", "ok"
                )
                await self.send_cmd(CMD_SET_STREAM, struct.pack("<H", 250))
                await self.send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO]))
                return {"connected": True, "mode": mode, "target": address}
            except Exception as exc:
                self._log(f"BLE 连接失败: {exc}", "err")
                try:
                    if getattr(client, "is_connected", False):
                        await client.disconnect()
                except Exception:
                    pass
                raise RuntimeError(f"BLE 连接失败: {exc}") from exc

        raise ValueError(f"不支持的连接模式: {mode}")

    def _handle_ble_disconnected(self, address: str) -> None:
        if self.mode == "ble" and self.connected:
            self._ble_client = None
            self._ble_notify_uuid = None
            self._ble_write_uuid = None
            self.connected = False
            self.target = ""
            self._emit_status()
            self._log(f"BLE 设备已断开: {address}", "err")

    async def disconnect(self, silent: bool = False) -> None:
        was_connected = self.connected

        if self._ser and self._ser.is_open:
            try:
                self._ser.write(pack_frame(CMD_SET_STREAM, struct.pack("<H", 0)))
            except Exception:
                pass
            self._ser_stop.set()
            if self._ser_thread and self._ser_thread.is_alive():
                self._ser_thread.join(timeout=0.35)
            try:
                self._ser.close()
            except Exception:
                pass
            self._ser = None

        if self._ble_client is not None:
            client = self._ble_client
            self._ble_client = None
            self._ble_notify_uuid = None
            self._ble_write_uuid = None
            try:
                if getattr(client, "is_connected", False):
                    await client.disconnect()
            except Exception:
                pass

        self.connected = False
        self.target = ""
        self._emit_status()
        if was_connected and not silent:
            self._log("连接已断开", "info")

    async def shutdown(self) -> None:
        await self.disconnect(silent=True)

    # ======================== 串口后台接收线程 ========================

    def _serial_rx_worker(self) -> None:
        while not self._ser_stop.is_set() and self._ser and self._ser.is_open:
            try:
                chunk = self._ser.read(64)
                if chunk and self._loop and self._loop.is_running():
                    self._loop.call_soon_threadsafe(self._on_raw_rx, chunk)
            except Exception as exc:
                if self._loop and self._loop.is_running():
                    self._loop.call_soon_threadsafe(self._on_serial_err, str(exc))
                break

    def _on_serial_err(self, err: str) -> None:
        self._log(f"串口异常: {err}", "err")
        if self._loop and self._loop.is_running():
            asyncio.create_task(self.disconnect(silent=True))

    # ======================== 数据收发与帧分发 ========================

    def _on_raw_rx(self, data: bytes) -> None:
        self.rx_bytes += len(data)
        self._raw_log("RX", data)
        for cmd, payload in self.parser.feed(data):
            self.rx_count += 1
            self._handle_rx_frame(cmd, payload)
        self._emit_stats()

    def _handle_rx_frame(self, cmd: int, payload: bytes) -> None:
        if cmd == CMD_RESP_TELEMETRY:
            parsed = parse_telemetry(payload)
            if parsed is not None:
                self.telemetry = parsed
                point = {
                    "t": int(time.time() * 1000),
                    "ts": _now_ts(),
                    "vout": parsed["vout"],
                    "iout": parsed["iout"],
                    "power": parsed["power"],
                    "ta": parsed["ta"],
                    "tb": parsed["tb"],
                    "fan": parsed["fan"],
                }
                self.history.append(point)
                self._emit("telemetry", {"telemetry": parsed, "point": point})

        elif cmd == CMD_RESP_ACK and len(payload) == 2:
            req_cmd, err = payload[0], payload[1]
            level = "ok" if err == 0 else "err"
            self._log(f"ACK cmd=0x{req_cmd:02X} -> {ERR_NAMES.get(err, str(err))}", level)

        elif cmd == CMD_RESP_DEVICE_INFO:
            info = parse_device_info(payload)
            if info is not None:
                self.device_info = info
                self._emit("device_info", info)
                self._log(
                    f"INFO: Proto={info['proto_ver']} FW={info['fw_ver']} "
                    f"V=[{info['vout_min_v']:.2f}~{info['vout_max_v']:.2f}V] "
                    f"Imax={info['iout_max_a']:.2f}A "
                    f"回采CV={info['dcv_mv']}mV CC={info['dcc_mv']}mV Izero={info['izero']}",
                    "ok",
                )

        elif cmd == CMD_RESP_PARAM and len(payload) == 5:
            pid, val = struct.unpack("<Bi", payload)
            self.param_values[pid] = val
            self._emit("param", {"id": pid, "value": val})
            self._log(f"PARAM [0x{pid:02X}] = {val}", "ok")

        elif cmd == CMD_RESP_ADC_RAW:
            parsed_adc = parse_adc_raw(payload)
            if parsed_adc is not None:
                self.adc_raw = parsed_adc
                self._emit("adc_raw", parsed_adc)

    async def send_raw(self, raw: bytes) -> bool:
        if not self.connected:
            self._log("未连接设备，无法发送", "err")
            raise RuntimeError("未连接设备，无法发送")

        if self.mode == "ble":
            if self._ble_client is None or not self._ble_write_uuid:
                raise RuntimeError("BLE 未就绪")
            async with self._ble_lock:
                for i in range(0, len(raw), 20):
                    await self._ble_client.write_gatt_char(
                        self._ble_write_uuid,
                        raw[i : i + 20],
                        response=self._ble_write_with_resp,
                    )
        else:
            if self._ser is None or not self._ser.is_open:
                raise RuntimeError("串口未打开")
            self._ser.write(raw)

        self.tx_count += 1
        self.tx_bytes += len(raw)
        self._raw_log("TX", raw)
        self._emit_stats()
        return True

    async def send_cmd(self, cmd: int, payload: bytes = b"") -> bool:
        return await self.send_raw(pack_frame(cmd, payload))

    async def send_custom(self, mode: str, text: str, append_crlf: bool = True) -> bool:
        s = text.strip()
        if not s:
            raise ValueError("发送内容不能为空")
        m = mode.upper()
        if m == "ASCII":
            data = s.encode("utf-8")
            if append_crlf:
                data += b"\r\n"
            return await self.send_raw(data)

        try:
            raw = bytes.fromhex(s.replace(",", " "))
        except ValueError as exc:
            raise ValueError(f"非法十六进制内容: {s}") from exc

        if m == "FRAME":
            if len(raw) < 1 or len(raw) > (1 + MAX_PAYLOAD):
                raise ValueError("自动封帧模式下需输入 1~15 字节: CMD [PAYLOAD]")
            return await self.send_raw(pack_frame(raw[0], raw[1:]))
        if m == "HEX":
            return await self.send_raw(raw)
        raise ValueError(f"未知发送模式: {mode}")

    # ======================== 业务控制指令 ========================

    async def set_power(self, on: bool) -> bool:
        return await self.send_cmd(CMD_SET_POWER, b"\x01" if on else b"\x00")

    async def set_vi(self, vout: float | None = None, iout: float | None = None) -> bool:
        v_10mv = 0xFFFF if vout is None else max(0, min(65534, int(round(vout * 100))))
        i_10ma = 0xFFFF if iout is None else max(0, min(65534, int(round(iout * 100))))
        return await self.send_cmd(CMD_SET_VI_TARGET, struct.pack("<HH", v_10mv, i_10ma))

    async def set_dac(self, cv: float | None = None, cc: float | None = None) -> bool:
        cv_val = 0xFFFF if cv is None else max(0, min(25000, int(round(cv * 10000))))
        cc_val = 0xFFFF if cc is None else max(0, min(25000, int(round(cc * 10000))))
        return await self.send_cmd(CMD_SET_DAC_RAW, struct.pack("<HH", cv_val, cc_val))

    async def set_fan(self, manual: bool, duty: int) -> bool:
        d = max(0, min(100, int(duty)))
        return await self.send_cmd(CMD_SET_FAN, bytes([1 if manual else 0, d if manual else 0]))

    async def sys_action(self, action: int) -> bool:
        return await self.send_cmd(CMD_SYS_ACTION, bytes([action & 0xFF]))

    async def set_stream(self, interval_ms: int) -> bool:
        ms = max(0, min(65535, int(interval_ms)))
        return await self.send_cmd(CMD_SET_STREAM, struct.pack("<H", ms))

    async def query_telemetry(self) -> bool:
        return await self.send_cmd(CMD_GET_TELEMETRY)

    async def param_get(self, param_id: int) -> bool:
        return await self.send_cmd(CMD_PARAM_GET, bytes([param_id & 0xFF]))

    async def param_set(self, param_id: int, value: int) -> bool:
        return await self.send_cmd(CMD_PARAM_SET, struct.pack("<Bi", param_id & 0xFF, int(value)))

    # ======================== 历史与日志管理 ========================

    def clear_history(self) -> None:
        self.history.clear()
        self._emit("history_cleared", {})

    def clear_logs(self, target: str) -> None:
        if target == "raw":
            self.raw_logs.clear()
        else:
            self.logs.clear()

    def export_history_csv(self) -> str:
        buf = io.StringIO()
        writer = csv.writer(buf)
        writer.writerow(["timestamp_ms", "time", "vout_V", "iout_A", "power_W", "ta_C", "tb_C", "fan_pct"])
        for pt in self.history:
            writer.writerow(
                [
                    pt["t"],
                    pt["ts"],
                    pt["vout"],
                    pt["iout"],
                    pt["power"],
                    "" if pt["ta"] is None else pt["ta"],
                    "" if pt["tb"] is None else pt["tb"],
                    "" if pt["fan"] is None else pt["fan"],
                ]
            )
        return buf.getvalue()
