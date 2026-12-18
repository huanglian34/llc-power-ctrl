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
import math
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
    SYS_ACT_GET_ADC_RAW,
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
        self._ack_waiters: dict[int, tuple[asyncio.Event, list[int]]] = {}
        self._adc_event = asyncio.Event()
        self._sweep_task: asyncio.Task[Any] | None = None
        self._sweep_cancel = asyncio.Event()
        self.sweep_state: dict[str, Any] = {
            "running": False,
            "config": None,
            "progress": 0,
            "total": 0,
            "current_channel": None,
            "current_set_v": None,
            "results": [],
            "summary": None,
            "error": None,
        }
        self.ble_mtu: int | None = None
        self.ble_max_payload: int = 20
        self.ble_tx_chunk: int = 20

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
            "vout_max_v": 79.60,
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
                "ble_mtu": self.ble_mtu,
                "ble_max_payload": self.ble_max_payload,
                "ble_tx_chunk": self.ble_tx_chunk,
                "ble_notify_uuid": self._ble_notify_uuid,
                "ble_write_uuid": self._ble_write_uuid,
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
                "ble_mtu": self.ble_mtu,
                "ble_max_payload": self.ble_max_payload,
                "ble_tx_chunk": self.ble_tx_chunk,
                "ble_notify_uuid": self._ble_notify_uuid,
                "ble_write_uuid": self._ble_write_uuid,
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
            "sweep": self.sweep_state,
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

    @staticmethod
    def _short_uuid(uuid: str) -> str:
        u = str(uuid).strip().lower()
        if len(u) == 36 and u.startswith("0000") and u.endswith("-0000-1000-8000-00805f9b34fb"):
            return u[4:8].upper()
        if len(u) == 4:
            return u.upper()
        return u[:8].upper()

    @staticmethod
    def _bytes_ascii(raw: bytes) -> str:
        return "".join(chr(b) if 32 <= b <= 126 else "." for b in raw)

    async def scan_ble(self, timeout: float = 3.0) -> list[dict[str, Any]]:
        if not BLE_AVAILABLE or BleakScanner is None:
            raise RuntimeError("当前环境未安装 bleak，无法扫描 BLE 设备")
        self._log(f"正在扫描周围 BLE 蓝牙设备 ({timeout:.0f}秒)...", "info")
        devices = await BleakScanner.discover(timeout=timeout, return_adv=True)
        items: list[dict[str, Any]] = []
        for dev, adv in devices.values():
            local_name = (adv.local_name or "").strip() if adv and adv.local_name else ""
            name = (dev.name or local_name or "Unknown").strip()
            rssi = adv.rssi if adv and adv.rssi is not None else -100
            tx_power = adv.tx_power if adv and getattr(adv, "tx_power", None) is not None else None

            raw_uuids = list(adv.service_uuids) if adv and getattr(adv, "service_uuids", None) else []
            service_uuids = [str(u).lower() for u in raw_uuids]
            short_uuids = [self._short_uuid(u) for u in service_uuids]

            mfg_list: list[dict[str, Any]] = []
            raw_mfg = adv.manufacturer_data if adv and getattr(adv, "manufacturer_data", None) else {}
            for cid, payload in raw_mfg.items():
                b = bytes(payload)
                mfg_list.append(
                    {
                        "company_id": f"0x{int(cid):04X}",
                        "hex": b.hex(" ").upper(),
                        "ascii": self._bytes_ascii(b),
                        "len": len(b),
                    }
                )

            svc_data_list: list[dict[str, Any]] = []
            raw_svc_data = adv.service_data if adv and getattr(adv, "service_data", None) else {}
            for suuid, payload in raw_svc_data.items():
                b = bytes(payload)
                svc_data_list.append(
                    {
                        "uuid": str(suuid).lower(),
                        "short_uuid": self._short_uuid(str(suuid)),
                        "hex": b.hex(" ").upper(),
                        "ascii": self._bytes_ascii(b),
                        "len": len(b),
                    }
                )

            upper = name.upper()
            recommended = any(k in upper for k in ("CH9141", "LLC", "POWER", "BLE")) or (
                "FFF0" in short_uuids
            )

            items.append(
                {
                    "name": name,
                    "local_name": local_name,
                    "address": dev.address,
                    "rssi": rssi,
                    "tx_power": tx_power,
                    "service_uuids": service_uuids,
                    "short_uuids": short_uuids,
                    "manufacturer_data": mfg_list,
                    "service_data": svc_data_list,
                    "recommended": recommended,
                    "label": f"{name} [{dev.address}] ({rssi}dBm)",
                }
            )

        def sort_key(it: dict[str, Any]) -> tuple[int, int]:
            prio = 0 if it["recommended"] else 1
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
                self._refresh_ble_mtu_fields(reset_tx_chunk=True)
                self.connected = True
                self.target = address
                self._emit_status()
                self._log(
                    f"BLE 连接成功! Notify={notify_uuid[-12:]} Write={write_uuid[-12:]} "
                    f"(resp={write_with_resp}, MTU={self.ble_mtu}B, 载荷={self.ble_max_payload}B)",
                    "ok",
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

    def _refresh_ble_mtu_fields(self, reset_tx_chunk: bool = False) -> None:
        client = self._ble_client
        if client is None:
            self.ble_mtu = None
            self.ble_max_payload = 20
            self.ble_tx_chunk = 20
            return

        mtu = 23
        try:
            raw_mtu = getattr(client, "mtu_size", None)
            if isinstance(raw_mtu, int) and raw_mtu >= 23:
                mtu = raw_mtu
        except Exception:
            mtu = 23

        max_payload = max(20, mtu - 3)
        try:
            if self._ble_write_uuid and client.services:
                ch = client.services.get_characteristic(self._ble_write_uuid)
                ch_max = getattr(ch, "max_write_without_response_size", None)
                if isinstance(ch_max, int) and ch_max >= 20:
                    max_payload = min(max_payload, ch_max)
        except Exception:
            pass

        self.ble_mtu = mtu
        self.ble_max_payload = max_payload
        if reset_tx_chunk:
            self.ble_tx_chunk = max_payload
        else:
            self.ble_tx_chunk = max(20, min(self.ble_tx_chunk, max_payload))

    async def read_ble_mtu(self) -> dict[str, Any]:
        if not self.connected or self.mode != "ble" or self._ble_client is None:
            raise RuntimeError("请先通过 BLE 蓝牙连接设备")
        backend = getattr(self._ble_client, "_backend", None)
        acquire = getattr(backend, "_acquire_mtu", None)
        if callable(acquire):
            try:
                await acquire()
            except Exception:
                pass
        self._refresh_ble_mtu_fields(reset_tx_chunk=False)
        self._emit_status()
        self._log(
            f"读取 BLE MTU: ATT_MTU={self.ble_mtu}B, 最大载荷={self.ble_max_payload}B, 当前分片={self.ble_tx_chunk}B",
            "ok",
        )
        return {
            "ble_mtu": self.ble_mtu,
            "ble_max_payload": self.ble_max_payload,
            "ble_tx_chunk": self.ble_tx_chunk,
        }

    async def negotiate_ble_mtu(self, target_mtu: int | None = None) -> dict[str, Any]:
        if not self.connected or self.mode != "ble" or self._ble_client is None:
            raise RuntimeError("请先通过 BLE 蓝牙连接设备")

        backend = getattr(self._ble_client, "_backend", None)
        acquire = getattr(backend, "_acquire_mtu", None)
        if callable(acquire):
            try:
                await acquire()
            except Exception:
                pass

        self._refresh_ble_mtu_fields(reset_tx_chunk=False)
        clamped = False
        if target_mtu is None:
            self.ble_tx_chunk = self.ble_max_payload
        else:
            if target_mtu < 23 or target_mtu > 517:
                raise ValueError("目标 ATT_MTU 需在 23 ~ 517 字节之间")
            desired_payload = max(20, target_mtu - 3)
            if desired_payload > self.ble_max_payload:
                clamped = True
                self.ble_tx_chunk = self.ble_max_payload
            else:
                self.ble_tx_chunk = desired_payload

        self._emit_status()
        if clamped:
            self._log(
                f"MTU 协商完成: 请求 {target_mtu}B 超出设备上限 {self.ble_mtu}B，已按设备最大载荷 {self.ble_tx_chunk}B 分片",
                "warn",
            )
        else:
            self._log(
                f"MTU 协商/应用完成: 设备 ATT_MTU={self.ble_mtu}B, 发送分片={self.ble_tx_chunk}B",
                "ok",
            )
        return {
            "ble_mtu": self.ble_mtu,
            "ble_max_payload": self.ble_max_payload,
            "ble_tx_chunk": self.ble_tx_chunk,
            "clamped": clamped,
        }

    def _handle_ble_disconnected(self, address: str) -> None:
        if self.mode == "ble" and self.connected:
            self._ble_client = None
            self._ble_notify_uuid = None
            self._ble_write_uuid = None
            self.ble_mtu = None
            self.ble_max_payload = 20
            self.ble_tx_chunk = 20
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

        self.ble_mtu = None
        self.ble_max_payload = 20
        self.ble_tx_chunk = 20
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
            waiter = self._ack_waiters.get(req_cmd)
            if waiter is not None:
                ev, err_box = waiter
                err_box.append(err)
                ev.set()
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
                self._adc_event.set()
                self._emit("adc_raw", parsed_adc)

    async def send_raw(self, raw: bytes) -> bool:
        if not self.connected:
            self._log("未连接设备，无法发送", "err")
            raise RuntimeError("未连接设备，无法发送")

        if self.mode == "ble":
            if self._ble_client is None or not self._ble_write_uuid:
                raise RuntimeError("BLE 未就绪")
            t0 = time.monotonic()
            chunk_size = max(20, min(self.ble_tx_chunk, self.ble_max_payload))
            try:
                async with self._ble_lock:
                    for i in range(0, len(raw), chunk_size):
                        await asyncio.wait_for(
                            self._ble_client.write_gatt_char(
                                self._ble_write_uuid,
                                raw[i : i + chunk_size],
                                response=self._ble_write_with_resp,
                            ),
                            timeout=2.5,
                        )
            except Exception as exc:
                self._log(f"BLE 发送失败: {exc}", "err")
                raise RuntimeError(f"BLE 发送失败: {exc}") from exc
            dt_ms = int((time.monotonic() - t0) * 1000)
            if dt_ms >= 300:
                self._log(f"BLE 写入耗时较长: {dt_ms} ms", "warn")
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

    async def send_cmd_reliable(
        self, cmd: int, payload: bytes = b"", retries: int = 2, ack_timeout: float = 0.45
    ) -> bool:
        frame = pack_frame(cmd, payload)
        for attempt in range(retries + 1):
            ev = asyncio.Event()
            err_box: list[int] = []
            self._ack_waiters[cmd] = (ev, err_box)
            try:
                await self.send_raw(frame)
                await asyncio.wait_for(ev.wait(), timeout=ack_timeout)
                err = err_box[0] if err_box else 0
                if err != 0:
                    err_name = ERR_NAMES.get(err, str(err))
                    raise RuntimeError(f"下位机拒绝指令 0x{cmd:02X}: {err_name}")
                return True
            except asyncio.TimeoutError:
                if attempt < retries:
                    self._log(
                        f"指令 0x{cmd:02X} 未收到 ACK，自动重试 ({attempt + 1}/{retries})",
                        "warn",
                    )
                else:
                    self._log(f"指令 0x{cmd:02X} 重试 {retries} 次后仍未收到下位机 ACK", "err")
                    raise RuntimeError(f"指令 0x{cmd:02X} 下位机无应答 (ACK 超时)")
            finally:
                cur_w = self._ack_waiters.get(cmd)
                if cur_w is not None and cur_w[0] is ev:
                    self._ack_waiters.pop(cmd, None)
        return False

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
        return await self.send_cmd_reliable(CMD_SET_POWER, b"\x01" if on else b"\x00")

    async def set_vi(self, vout: float | None = None, iout: float | None = None) -> bool:
        v_10mv = 0xFFFF if vout is None else max(0, min(65534, int(round(vout * 100))))
        i_10ma = 0xFFFF if iout is None else max(0, min(65534, int(round(iout * 100))))
        return await self.send_cmd_reliable(CMD_SET_VI_TARGET, struct.pack("<HH", v_10mv, i_10ma))

    async def set_dac(self, cv: float | None = None, cc: float | None = None) -> bool:
        cv_val = 0xFFFF if cv is None else max(0, min(25000, int(round(cv * 10000))))
        cc_val = 0xFFFF if cc is None else max(0, min(25000, int(round(cc * 10000))))
        return await self.send_cmd_reliable(CMD_SET_DAC_RAW, struct.pack("<HH", cv_val, cc_val))

    async def set_fan(self, manual: bool, duty: int) -> bool:
        d = max(0, min(100, int(duty)))
        return await self.send_cmd(CMD_SET_FAN, bytes([1 if manual else 0, d if manual else 0]))

    async def sys_action(self, action: int) -> bool:
        act = action & 0xFF
        if act in (1, 2, 5, 6):
            timeout = 1.2 if act in (5, 6) else 0.5
            return await self.send_cmd_reliable(CMD_SYS_ACTION, bytes([act]), ack_timeout=timeout)
        return await self.send_cmd(CMD_SYS_ACTION, bytes([act]))

    async def set_stream(self, interval_ms: int) -> bool:
        ms = max(0, min(65535, int(interval_ms)))
        return await self.send_cmd_reliable(CMD_SET_STREAM, struct.pack("<H", ms))

    async def query_telemetry(self) -> bool:
        return await self.send_cmd(CMD_GET_TELEMETRY)

    async def param_get(self, param_id: int) -> bool:
        return await self.send_cmd(CMD_PARAM_GET, bytes([param_id & 0xFF]))

    async def param_set(self, param_id: int, value: int) -> bool:
        return await self.send_cmd_reliable(
            CMD_PARAM_SET, struct.pack("<Bi", param_id & 0xFF, int(value))
        )

    # ======================== 历史与日志管理 ========================

    def clear_history(self) -> None:
        self.history.clear()
        self._emit("history_cleared", {})

    def clear_logs(self, target: str) -> None:
        if target == "raw":
            self.raw_logs.clear()
        else:
            self.logs.clear()

    # ======================== DAC-ADC 自动扫点测试 ========================

    def _compute_sweep_summary(
        self, results: list[dict[str, Any]], threshold_mv: float
    ) -> dict[str, Any] | None:
        if not results:
            return None
        abs_errs = [abs(float(r["err_mv"])) for r in results]
        max_idx = max(range(len(results)), key=lambda i: abs_errs[i])
        max_item = results[max_idx]
        avg_abs = sum(abs_errs) / len(abs_errs)
        rmse = math.sqrt(sum(e * e for e in abs_errs) / len(abs_errs))
        pass_cnt = sum(1 for r in results if r["passed"])
        return {
            "passed": pass_cnt == len(results),
            "count": len(results),
            "pass_count": pass_cnt,
            "threshold_mv": threshold_mv,
            "max_abs_err_mv": round(abs_errs[max_idx], 2),
            "max_err_mv": round(float(max_item["err_mv"]), 2),
            "max_err_at_v": max_item["set_v"],
            "max_err_ch": max_item["channel"],
            "avg_abs_err_mv": round(avg_abs, 2),
            "rmse_mv": round(rmse, 2),
        }

    async def start_sweep(
        self,
        channel: str = "cv",
        start_v: float = 0.10,
        stop_v: float = 2.40,
        step_v: float = 0.10,
        settle_ms: int = 260,
        samples_per_point: int = 3,
        threshold_mv: float = 5.0,
    ) -> dict[str, Any]:
        if not self.connected:
            raise RuntimeError("请先连接设备")
        if self.telemetry.get("state_code", 0) != 0:
            raise RuntimeError("请在 STANDBY 待机态（关闭主输出）下执行自动扫点测试")
        if self._sweep_task is not None and not self._sweep_task.done():
            raise RuntimeError("自动扫点测试正在运行中")

        ch_norm = channel.lower()
        if ch_norm not in ("cv", "cc", "both"):
            raise ValueError("通道必须为 cv、cc 或 both")
        if start_v < 0.0 or stop_v > 2.5 or stop_v <= start_v:
            raise ValueError("电压范围非法，需满足 0.0 <= 起始 < 终止 <= 2.5 V")
        if step_v < 0.01 or step_v > 1.0:
            raise ValueError("步进需在 0.01 ~ 1.00 V 之间")

        settle_ms = max(60, min(3000, int(settle_ms)))
        samples_per_point = max(1, min(10, int(samples_per_point)))
        threshold_mv = max(0.5, min(100.0, float(threshold_mv)))

        voltages: list[float] = []
        v = start_v
        while v <= stop_v + 1e-6 and len(voltages) < 251:
            voltages.append(round(min(2.5, v), 4))
            v += step_v
        if not voltages or abs(voltages[-1] - stop_v) > 1e-4:
            if len(voltages) < 251:
                voltages.append(round(stop_v, 4))

        channels = ["cv", "cc"] if ch_norm == "both" else [ch_norm]
        plan = [(c, vv) for c in channels for vv in voltages]

        cfg = {
            "channel": ch_norm,
            "start_v": round(start_v, 4),
            "stop_v": round(stop_v, 4),
            "step_v": round(step_v, 4),
            "settle_ms": settle_ms,
            "samples_per_point": samples_per_point,
            "threshold_mv": threshold_mv,
        }
        self._sweep_cancel.clear()
        self.sweep_state = {
            "running": True,
            "config": cfg,
            "progress": 0,
            "total": len(plan),
            "current_channel": channels[0],
            "current_set_v": voltages[0],
            "results": [],
            "summary": None,
            "error": None,
        }
        self._emit("sweep", self.sweep_state)
        self._log(
            f"开始 DAC-ADC 自动扫点测试: 通道={ch_norm.upper()}, "
            f"{start_v:.2f}~{stop_v:.2f}V (步进 {step_v:.2f}V, 共 {len(plan)} 点, 稳定 {settle_ms}ms)",
            "info",
        )
        self._sweep_task = asyncio.create_task(self._run_sweep_task(plan, cfg))
        return self.sweep_state

    async def stop_sweep(self) -> dict[str, Any]:
        self._sweep_cancel.set()
        if self._sweep_task is not None and not self._sweep_task.done():
            try:
                await asyncio.wait_for(self._sweep_task, timeout=2.0)
            except Exception:
                pass
        return self.sweep_state

    async def _sleep_cancelable(self, sec: float) -> bool:
        deadline = time.monotonic() + sec
        while time.monotonic() < deadline:
            if self._sweep_cancel.is_set() or not self.connected:
                return False
            await asyncio.sleep(min(0.05, max(0.005, deadline - time.monotonic())))
        return not self._sweep_cancel.is_set() and self.connected

    async def _run_sweep_task(
        self, plan: list[tuple[str, float]], cfg: dict[str, Any]
    ) -> None:
        orig_cv = self.telemetry.get("dac_cv")
        orig_cc = self.telemetry.get("dac_cc")
        results: list[dict[str, Any]] = []
        err_msg: str | None = None

        try:
            # 扫点前先同步一次最新 VDDA 基准
            try:
                await self.param_get(0x05)
                await asyncio.sleep(0.06)
            except Exception:
                pass

            for idx, (ch, set_v) in enumerate(plan):
                if self._sweep_cancel.is_set():
                    err_msg = "测试已手动中止"
                    break
                if not self.connected:
                    err_msg = "连接已断开，测试中止"
                    break
                if self.telemetry.get("state_code", 0) != 0:
                    err_msg = "检测到设备退出 STANDBY 待机态，测试自动中止"
                    break

                self.sweep_state["current_channel"] = ch
                self.sweep_state["current_set_v"] = set_v

                if ch == "cv":
                    await self.set_dac(set_v, None)
                else:
                    await self.set_dac(None, set_v)

                # 首点或切换通道后的第一点往往存在大电压阶跃，额外多等一点让 2 阶 RC + IIR 充分收敛
                is_first_of_ch = idx == 0 or plan[idx - 1][0] != ch
                wait_ms = cfg["settle_ms"] + (min(400, cfg["settle_ms"]) if is_first_of_ch else 0)
                if not await self._sleep_cancelable(wait_ms / 1000.0):
                    err_msg = "测试已中止"
                    break

                raw_list: list[int] = []
                adc_key = "dac_cv" if ch == "cv" else "dac_cc"
                for _ in range(cfg["samples_per_point"]):
                    if self._sweep_cancel.is_set() or not self.connected:
                        break
                    self._adc_event.clear()
                    await self.send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_ADC_RAW]))
                    try:
                        await asyncio.wait_for(self._adc_event.wait(), timeout=0.5)
                    except asyncio.TimeoutError:
                        pass
                    val = self.adc_raw.get(adc_key)
                    if val is not None:
                        raw_list.append(int(val))
                    await asyncio.sleep(0.025)

                if not raw_list:
                    err_msg = f"点 {set_v:.3f}V 未收到 ADC 回采帧"
                    break

                avg_raw = sum(raw_list) / len(raw_list)
                vdda = int(self.param_values.get(0x05, 3300))
                meas_mv = round((avg_raw * vdda) / 4095.0, 2)
                set_mv = round(set_v * 1000.0, 2)
                err_mv = round(meas_mv - set_mv, 2)
                passed = abs(err_mv) <= float(cfg["threshold_mv"])

                results.append(
                    {
                        "idx": idx + 1,
                        "channel": ch,
                        "set_v": set_v,
                        "set_mv": set_mv,
                        "adc_raw": round(avg_raw, 1),
                        "meas_mv": meas_mv,
                        "err_mv": err_mv,
                        "passed": passed,
                    }
                )
                self.sweep_state["results"] = results
                self.sweep_state["progress"] = idx + 1
                self.sweep_state["summary"] = self._compute_sweep_summary(
                    results, float(cfg["threshold_mv"])
                )
                self._emit("sweep", self.sweep_state)

        except Exception as exc:
            err_msg = str(exc)
            self._log(f"自动扫点测试异常: {err_msg}", "err")
        finally:
            # 恢复测试前的 DAC 设定值
            if self.connected and self.telemetry.get("state_code", 0) == 0:
                try:
                    if orig_cv is not None or orig_cc is not None:
                        await self.set_dac(orig_cv, orig_cc)
                except Exception:
                    pass

            self.sweep_state["running"] = False
            self.sweep_state["error"] = err_msg
            self.sweep_state["results"] = results
            self.sweep_state["summary"] = self._compute_sweep_summary(
                results, float(cfg["threshold_mv"])
            )
            self._emit("sweep", self.sweep_state)

            summary = self.sweep_state["summary"]
            if err_msg:
                self._log(f"自动扫点结束 ({err_msg})", "warn")
            elif summary:
                verdict = "PASS" if summary["passed"] else "FAIL"
                self._log(
                    f"自动扫点完成 [{verdict}]: {summary['pass_count']}/{summary['count']} 通过, "
                    f"最大偏差 {summary['max_err_mv']:+.2f}mV @ {summary['max_err_at_v']:.2f}V, "
                    f"RMSE={summary['rmse_mv']:.2f}mV",
                    "ok" if summary["passed"] else "warn",
                )

    def export_sweep_csv(self) -> str:
        buf = io.StringIO()
        writer = csv.writer(buf)
        writer.writerow(["idx", "channel", "set_V", "set_mV", "adc_raw", "meas_mV", "err_mV", "result"])
        for row in self.sweep_state.get("results", []):
            writer.writerow(
                [
                    row["idx"],
                    row["channel"].upper(),
                    f"{row['set_v']:.4f}",
                    f"{row['set_mv']:.2f}",
                    f"{row['adc_raw']:.1f}",
                    f"{row['meas_mv']:.2f}",
                    f"{row['err_mv']:+.2f}",
                    "PASS" if row["passed"] else "FAIL",
                ]
            )
        return buf.getvalue()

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
