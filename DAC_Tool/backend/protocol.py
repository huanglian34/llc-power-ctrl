#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LLC 数控电源二进制通信协议 v1.0 解析与封帧模块
"""

from __future__ import annotations

import struct
from typing import Any

# ======================== 协议与 BLE 常量 ========================
SOF0 = 0xAA
SOF1 = 0x55
MAX_PAYLOAD = 14

CMD_GET_TELEMETRY = 0x01
CMD_SET_POWER = 0x02
CMD_SET_DAC_RAW = 0x03
CMD_SET_VI_TARGET = 0x04
CMD_SET_FAN = 0x05
CMD_SYS_ACTION = 0x06
CMD_SET_STREAM = 0x07
CMD_PARAM_GET = 0x08
CMD_PARAM_SET = 0x09

CMD_RESP_TELEMETRY = 0x81
CMD_RESP_ACK = 0x82
CMD_RESP_DEVICE_INFO = 0x83
CMD_RESP_PARAM = 0x84
CMD_RESP_ADC_RAW = 0x85

SYS_ACT_CLEAR_FAULT = 0x01
SYS_ACT_CAL_ZERO = 0x02
SYS_ACT_GET_INFO = 0x03
SYS_ACT_GET_ADC_RAW = 0x04
SYS_ACT_SAVE_CALIB = 0x05
SYS_ACT_RESET_CALIB = 0x06

CH9141_NOTIFY_UUID = "0000fff1-0000-1000-8000-00805f9b34fb"
CH9141_WRITE_UUID = "0000fff2-0000-1000-8000-00805f9b34fb"

ERR_NAMES: dict[int, str] = {
    0: "OK",
    1: "CRC_ERR",
    2: "UNKNOWN_CMD",
    3: "BAD_PARAM",
    4: "FAULT_LOCK",
}

STATE_NAMES: dict[int, str] = {
    0: "STANDBY",
    1: "SOFTSTART",
    2: "RUNNING",
    3: "FAULT",
}

PARAMS: list[dict[str, Any]] = [
    {"id": 0x01, "name": "OVP 过压阈值 (mV)", "default": 83000, "unit": "mV"},
    {"id": 0x02, "name": "OCP 过流阈值 (mA)", "default": 28000, "unit": "mA"},
    {"id": 0x03, "name": "OTP 过温阈值 (0.1°C)", "default": 850, "unit": "0.1°C"},
    {"id": 0x04, "name": "电流灵敏度 (mV/A)", "default": 100, "unit": "mV/A"},
    {"id": 0x05, "name": "ADC VDDA 标定 (mV)", "default": 3300, "unit": "mV"},
    {"id": 0x06, "name": "DAC_CV 增益 (x10000)", "default": 10000, "unit": ""},
    {"id": 0x07, "name": "DAC_CV 零偏 (0.1mV)", "default": 0, "unit": "0.1mV"},
    {"id": 0x08, "name": "DAC_CC 增益 (x10000)", "default": 10000, "unit": ""},
    {"id": 0x09, "name": "DAC_CC 零偏 (0.1mV)", "default": 0, "unit": "0.1mV"},
]

DEFAULT_CUSTOM_CMDS: list[dict[str, str]] = [
    {"name": "设电压 48.0V", "mode": "FRAME", "data": "04 C0 12 FF FF"},
    {"name": "设限流 5.0A", "mode": "FRAME", "data": "04 FF FF F4 01"},
    {"name": "设 DAC_CV=1.5V", "mode": "FRAME", "data": "03 98 3A FF FF"},
    {"name": "查 OVP 参数", "mode": "FRAME", "data": "08 01"},
    {"name": "BLE AT 测试", "mode": "ASCII", "data": "AT"},
    {"name": "原始 Hex 查遥测", "mode": "HEX", "data": "AA 55 00 01 C0 70"},
]


def crc16_modbus(data: bytes) -> int:
    crc = 0xFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            if crc & 1:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc >>= 1
    return crc


def pack_frame(cmd: int, payload: bytes = b"") -> bytes:
    if len(payload) > MAX_PAYLOAD:
        raise ValueError("Payload exceeds 14 bytes")
    body = bytes([len(payload), cmd]) + payload
    crc = crc16_modbus(body)
    return bytes([SOF0, SOF1]) + body + struct.pack("<H", crc)


class FrameParser:
    """字节流二进制帧解析状态机"""

    def __init__(self) -> None:
        self._buf = bytearray()
        self.crc_errors = 0

    def reset(self) -> None:
        self._buf.clear()

    def feed(self, data: bytes) -> list[tuple[int, bytes]]:
        frames: list[tuple[int, bytes]] = []
        self._buf.extend(data)

        while len(self._buf) >= 6:
            if self._buf[0] != SOF0:
                del self._buf[0]
                continue
            if self._buf[1] != SOF1:
                del self._buf[0]
                continue

            plen = self._buf[2]
            if plen > MAX_PAYLOAD:
                del self._buf[:2]
                continue

            total = 6 + plen
            if len(self._buf) < total:
                break

            raw_frame = bytes(self._buf[:total])
            calc_crc = crc16_modbus(raw_frame[2 : 4 + plen])
            rx_crc = struct.unpack_from("<H", raw_frame, 4 + plen)[0]
            if calc_crc == rx_crc:
                cmd = raw_frame[3]
                payload = raw_frame[4 : 4 + plen]
                frames.append((cmd, payload))
                del self._buf[:total]
            else:
                self.crc_errors += 1
                del self._buf[:2]

        return frames


def parse_telemetry(payload: bytes) -> dict[str, Any] | None:
    if len(payload) != 14:
        return None
    v10, i10, dcv, dcc, ta, tb, flags, fan = struct.unpack("<HHHHhhBB", payload)
    vout = round(v10 / 100.0, 2)
    iout = round(i10 / 100.0, 2)
    power = round(vout * iout, 2)
    state_code = flags & 0x03

    faults: list[str] = []
    if flags & 0x04:
        faults.append("OVP")
    if flags & 0x08:
        faults.append("OCP")
    if flags & 0x10:
        faults.append("OTP")

    return {
        "vout": vout,
        "iout": iout,
        "power": power,
        "dac_cv": round(dcv / 10000.0, 4),
        "dac_cc": round(dcc / 10000.0, 4),
        "ta": None if ta == -999 else round(ta / 10.0, 1),
        "tb": None if tb == -999 else round(tb / 10.0, 1),
        "state_code": state_code,
        "state": STATE_NAMES.get(state_code, "UNKNOWN"),
        "cc_mode": bool(flags & 0x40),
        "fan_manual": bool(flags & 0x20),
        "fan": fan,
        "faults": faults,
        "flags": flags,
    }


def parse_device_info(payload: bytes) -> dict[str, Any] | None:
    if len(payload) != 14:
        return None
    pver, fver, vmin, vmax, imax, dcv_m, dcc_m, izero = struct.unpack("<BBHHHHHH", payload)
    return {
        "proto_ver": f"0x{pver:02X}",
        "fw_ver": f"0x{fver:02X}",
        "vout_min_v": round(vmin / 100.0, 2),
        "vout_max_v": round(vmax / 100.0, 2),
        "iout_max_a": round(imax / 100.0, 2),
        "dcv_mv": dcv_m,
        "dcc_mv": dcc_m,
        "izero": izero,
    }


def parse_adc_raw(payload: bytes) -> dict[str, int] | None:
    if len(payload) != 12:
        return None
    vout, dac_cv, iout, dac_cc, temp_a, temp_b = struct.unpack("<6H", payload)
    return {
        "vout": vout,
        "dac_cv": dac_cv,
        "iout": iout,
        "dac_cc": dac_cc,
        "temp_a": temp_a,
        "temp_b": temp_b,
    }
