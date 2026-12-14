#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LLC 数控电源上位机 (串口 + BLE 蓝牙直连, 二进制通信协议 v1.0)
双标签页设计:
  Tab 1 [电源监控与控制]: 实时遥测仪表盘 / 开关机 / VOUT&IOUT / DAC / 风扇 / 在线参数标定
  Tab 2 [通信调试终端]  : 基本协议快捷命令 / 自定义命令槽(封帧·原始Hex·ASCII) / 定时发送 / 原始收发监视器
"""

import asyncio
import ctypes
import datetime
import os
import queue
import struct
import sys
import threading
import tkinter as tk
from pathlib import Path
from tkinter import messagebox, ttk

_VENV_SITE = Path(__file__).resolve().parent / ".venv" / "Lib" / "site-packages"
if _VENV_SITE.is_dir() and str(_VENV_SITE) not in sys.path:
    sys.path.insert(0, str(_VENV_SITE))

import serial
import serial.tools.list_ports

try:
    from bleak import BleakClient, BleakScanner

    BLE_AVAILABLE = True
except ImportError:
    BleakClient = None
    BleakScanner = None
    BLE_AVAILABLE = False


def _fix_windows_env() -> None:
    """兼容 Windows 虚拟环境 Tcl/Tk 路径并开启高 DPI 清晰渲染"""
    tcl_root = Path(sys.base_prefix) / "tcl"
    tcl_dir = tcl_root / "tcl8.6"
    tk_dir = tcl_root / "tk8.6"
    if tcl_dir.is_dir() and "TCL_LIBRARY" not in os.environ:
        os.environ["TCL_LIBRARY"] = str(tcl_dir)
    if tk_dir.is_dir() and "TK_LIBRARY" not in os.environ:
        os.environ["TK_LIBRARY"] = str(tk_dir)

    if sys.platform == "win32":
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            pass


_fix_windows_env()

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

SYS_ACT_CLEAR_FAULT = 0x01
SYS_ACT_CAL_ZERO = 0x02
SYS_ACT_GET_INFO = 0x03

CH9141_NOTIFY_UUID = "0000fff1-0000-1000-8000-00805f9b34fb"
CH9141_WRITE_UUID = "0000fff2-0000-1000-8000-00805f9b34fb"

ERR_NAMES = {
    0: "OK",
    1: "CRC_ERR",
    2: "UNKNOWN_CMD",
    3: "BAD_PARAM",
    4: "FAULT_LOCK",
}

STATE_NAMES = {
    0: "STANDBY",
    1: "SOFTSTART",
    2: "RUNNING",
    3: "FAULT",
}

PARAMS = [
    (0x01, "OVP 过压阈值 (mV)", 65000),
    (0x02, "OCP 过流阈值 (mA)", 28000),
    (0x03, "OTP 过温阈值 (0.1°C)", 850),
    (0x04, "电流灵敏度 (mV/A)", 100),
    (0x05, "ADC VDDA 标定 (mV)", 3300),
]

# 调试页预置自定义命令槽: (名称, 模式[FRAME|HEX|ASCII], 内容)
DEFAULT_CUSTOM_CMDS = [
    ("设电压 48.0V", "FRAME", "04 C0 12 FF FF"),
    ("设限流 5.0A", "FRAME", "04 FF FF F4 01"),
    ("设 DAC_CV=1.5V", "FRAME", "03 98 3A FF FF"),
    ("查 OVP 参数", "FRAME", "08 01"),
    ("BLE AT 测试", "ASCII", "AT"),
    ("原始 Hex 查遥测", "HEX", "AA 55 00 01 C0 70"),
]

# ======================== 现代工业浅色卡片配色体系 ========================
UI_BG = "#F1F5F9"
UI_CARD = "#FFFFFF"
UI_BORDER = "#CBD5E1"
UI_DIVIDER = "#E2E8F0"
UI_TEXT = "#0F172A"
UI_MUTED = "#64748B"
UI_PRIMARY = "#2563EB"
UI_PRIMARY_HOVER = "#1D4ED8"
UI_SUCCESS = "#059669"
UI_SUCCESS_BG = "#ECFDF5"
UI_SUCCESS_HOVER = "#047857"
UI_DANGER = "#DC2626"
UI_DANGER_BG = "#FEF2F2"
UI_DANGER_HOVER = "#B91C1C"
UI_WARN = "#D97706"
UI_WARN_BG = "#FFFBEB"
UI_INFO_BG = "#EFF6FF"
UI_TERM_BG = "#0F172A"
UI_TERM_FG = "#E2E8F0"

FONT_UI = "Microsoft YaHei UI"
FONT_MONO = "Consolas"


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


class BleTransport:
    """基于 bleak 的后台异步 BLE GATT 透传客户端"""

    def __init__(self, event_queue: queue.Queue[tuple[str, object]]) -> None:
        self._q = event_queue
        self._loop = asyncio.new_event_loop()
        self._thread = threading.Thread(target=self._run_loop, daemon=True)
        self._thread.start()

        self._client: object | None = None
        self._notify_uuid: str | None = None
        self._write_uuid: str | None = None
        self._write_with_resp = False

    def _run_loop(self) -> None:
        asyncio.set_event_loop(self._loop)
        self._loop.run_forever()

    @property
    def is_connected(self) -> bool:
        return self._client is not None and bool(getattr(self._client, "is_connected", False))

    def scan_async(self, timeout: float = 3.0) -> None:
        asyncio.run_coroutine_threadsafe(self._do_scan(timeout), self._loop)

    def connect_async(self, address: str) -> None:
        asyncio.run_coroutine_threadsafe(self._do_connect(address), self._loop)

    def disconnect_async(self) -> None:
        asyncio.run_coroutine_threadsafe(self._do_disconnect(), self._loop)

    def send_async(self, data: bytes) -> None:
        if self.is_connected and self._write_uuid:
            asyncio.run_coroutine_threadsafe(self._do_write(data), self._loop)

    def shutdown(self) -> None:
        try:
            fut = asyncio.run_coroutine_threadsafe(self._do_disconnect(), self._loop)
            fut.result(timeout=1.5)
        except Exception:
            pass
        self._loop.call_soon_threadsafe(self._loop.stop)

    async def _do_scan(self, timeout: float) -> None:
        try:
            devices = await BleakScanner.discover(timeout=timeout, return_adv=True)
            items: list[tuple[str, str, int]] = []
            for dev, adv in devices.values():
                name = (dev.name or adv.local_name or "Unknown").strip()
                rssi = adv.rssi if adv and adv.rssi is not None else -100
                items.append((name, dev.address, rssi))

            def sort_key(it: tuple[str, str, int]) -> tuple[int, int]:
                upper = it[0].upper()
                prio = 0 if any(k in upper for k in ("CH9141", "LLC", "POWER", "BLE")) else 1
                return (prio, -it[2])

            items.sort(key=sort_key)
            self._q.put(("ble_scan_done", items))
        except Exception as exc:
            self._q.put(("ble_err", f"BLE 扫描失败: {exc}"))

    async def _do_connect(self, address: str) -> None:
        try:
            await self._do_disconnect()

            def on_disc(_client: object) -> None:
                self._q.put(("ble_disconnected", address))

            client = BleakClient(address, disconnected_callback=on_disc, timeout=8.0)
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
                    elif u == CH9141_WRITE_UUID and ("write" in props or "write-without-response" in props):
                        write_uuid = ch.uuid
                        write_with_resp = "write-without-response" not in props
                    else:
                        if fallback_notify is None and "notify" in props:
                            fallback_notify = ch.uuid
                        if fallback_write is None and ("write" in props or "write-without-response" in props):
                            fallback_write = (ch.uuid, "write-without-response" not in props)

            if notify_uuid is None:
                notify_uuid = fallback_notify
            if write_uuid is None and fallback_write is not None:
                write_uuid, write_with_resp = fallback_write

            if notify_uuid is None or write_uuid is None:
                await client.disconnect()
                self._q.put(("ble_err", "未找到可用的 BLE Notify/Write 透传特征"))
                return

            def on_notify(_sender: object, data: bytearray) -> None:
                self._q.put(("raw", bytes(data)))

            await client.start_notify(notify_uuid, on_notify)

            self._client = client
            self._notify_uuid = notify_uuid
            self._write_uuid = write_uuid
            self._write_with_resp = write_with_resp
            self._q.put(("ble_connected", (address, notify_uuid, write_uuid)))
        except Exception as exc:
            self._q.put(("ble_err", f"BLE 连接失败: {exc}"))

    async def _do_disconnect(self) -> None:
        client = self._client
        self._client = None
        self._notify_uuid = None
        self._write_uuid = None
        if client is not None:
            try:
                if getattr(client, "is_connected", False):
                    await client.disconnect()
            except Exception:
                pass

    async def _do_write(self, data: bytes) -> None:
        if not self.is_connected or not self._write_uuid:
            return
        try:
            for i in range(0, len(data), 20):
                await self._client.write_gatt_char(  # type: ignore[union-attr]
                    self._write_uuid,
                    data[i : i + 20],
                    response=self._write_with_resp,
                )
        except Exception as exc:
            self._q.put(("ble_err", f"BLE 发送失败: {exc}"))


class LlcPowerHostApp:
    def __init__(self, root: tk.Tk) -> None:
        self.root = root
        self.root.title("LLC 数控电源上位机 — Serial & BLE")
        self.root.configure(bg=UI_BG)

        self.transport_mode = tk.StringVar(value="serial")
        self.ser: serial.Serial | None = None
        self.rx_stop = threading.Event()
        self.rx_thread: threading.Thread | None = None
        self.rx_queue: queue.Queue[tuple[str, object]] = queue.Queue()
        self.parser = FrameParser()
        self.ble = BleTransport(self.rx_queue) if BLE_AVAILABLE else None
        self.ble_devices: dict[str, str] = {}

        self.tx_count = 0
        self.rx_count = 0
        self.tx_bytes = 0
        self.rx_bytes = 0

        self.vout_min_v = 39.27
        self.vout_max_v = 62.00
        self.iout_max_a = 25.00

        # 调试页状态变量
        self.dbg_send_mode = tk.StringVar(value="FRAME")  # FRAME | HEX | ASCII
        self.dbg_append_crlf = tk.BooleanVar(value=True)
        self.dbg_view_mode = tk.StringVar(value="HEX")    # HEX | ASCII | BOTH
        self.dbg_repeat_en = tk.BooleanVar(value=False)
        self.dbg_repeat_ms = tk.StringVar(value="500")
        self._repeat_after_id: str | None = None
        self.custom_slots: list[tuple[tk.StringVar, tk.StringVar, tk.StringVar]] = []

        self._setup_styles()
        self._build_ui()
        self._fit_window_to_dpi()
        self._refresh_ports()
        self._poll_rx_queue()
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

    # ======================== 现代样式系统 ========================

    def _setup_styles(self) -> None:
        style = ttk.Style(self.root)
        style.theme_use("clam")

        style.configure(".", font=(FONT_UI, 9), background=UI_BG, foreground=UI_TEXT)
        style.configure("App.TFrame", background=UI_BG)
        style.configure("Card.TFrame", background=UI_CARD)
        style.configure("Card.TLabel", background=UI_CARD, foreground=UI_TEXT, font=(FONT_UI, 9))
        style.configure("Muted.TLabel", background=UI_CARD, foreground=UI_MUTED, font=(FONT_UI, 9))
        style.configure("CardTitle.TLabel", background=UI_CARD, foreground=UI_TEXT, font=(FONT_UI, 10, "bold"))
        style.configure("Card.TRadiobutton", background=UI_CARD, foreground=UI_TEXT, font=(FONT_UI, 9))
        style.configure("Card.TCheckbutton", background=UI_CARD, foreground=UI_TEXT, font=(FONT_UI, 9))

        # 标签页样式
        style.configure("TNotebook", background=UI_BG, borderwidth=0)
        style.configure(
            "TNotebook.Tab",
            background="#E2E8F0",
            foreground="#475569",
            padding=(16, 7),
            font=(FONT_UI, 9, "bold"),
            borderwidth=0,
        )
        style.map(
            "TNotebook.Tab",
            background=[("selected", UI_CARD), ("active", "#CBD5E1")],
            foreground=[("selected", UI_PRIMARY)],
        )

        # 按钮
        style.configure(
            "TButton",
            background="#F8FAFC",
            foreground=UI_TEXT,
            bordercolor=UI_BORDER,
            lightcolor="#F8FAFC",
            darkcolor="#F8FAFC",
            padding=(10, 5),
            font=(FONT_UI, 9),
        )
        style.map(
            "TButton",
            background=[("active", "#E2E8F0"), ("pressed", "#CBD5E1"), ("disabled", "#F1F5F9")],
            foreground=[("disabled", "#94A3B8")],
        )

        style.configure(
            "Primary.TButton",
            background=UI_PRIMARY,
            foreground="#FFFFFF",
            bordercolor=UI_PRIMARY,
            lightcolor=UI_PRIMARY,
            darkcolor=UI_PRIMARY,
            padding=(12, 5),
            font=(FONT_UI, 9, "bold"),
        )
        style.map(
            "Primary.TButton",
            background=[("active", UI_PRIMARY_HOVER), ("pressed", "#1E40AF"), ("disabled", "#93C5FD")],
            foreground=[("disabled", "#EFF6FF")],
        )

        style.configure(
            "Success.TButton",
            background=UI_SUCCESS,
            foreground="#FFFFFF",
            bordercolor=UI_SUCCESS,
            lightcolor=UI_SUCCESS,
            darkcolor=UI_SUCCESS,
            padding=(14, 6),
            font=(FONT_UI, 9, "bold"),
        )
        style.map("Success.TButton", background=[("active", UI_SUCCESS_HOVER), ("pressed", "#065F46")])

        style.configure(
            "Danger.TButton",
            background=UI_DANGER,
            foreground="#FFFFFF",
            bordercolor=UI_DANGER,
            lightcolor=UI_DANGER,
            darkcolor=UI_DANGER,
            padding=(14, 6),
            font=(FONT_UI, 9, "bold"),
        )
        style.map("Danger.TButton", background=[("active", UI_DANGER_HOVER), ("pressed", "#991B1B")])

        style.configure(
            "TEntry",
            fieldbackground="#FFFFFF",
            foreground=UI_TEXT,
            bordercolor=UI_BORDER,
            lightcolor=UI_BORDER,
            darkcolor=UI_BORDER,
            padding=(6, 4),
        )
        style.configure(
            "TCombobox",
            fieldbackground="#FFFFFF",
            background="#F8FAFC",
            foreground=UI_TEXT,
            bordercolor=UI_BORDER,
            arrowcolor=UI_MUTED,
            padding=(6, 4),
        )
        style.map("TCombobox", fieldbackground=[("readonly", "#FFFFFF")])
        style.configure(
            "Horizontal.TScale",
            background=UI_CARD,
            troughcolor="#E2E8F0",
            bordercolor="#E2E8F0",
            sliderthickness=16,
        )

    def _make_card(self, parent: tk.Widget, title: str | None = None, pad: int = 12) -> tuple[tk.Frame, ttk.Frame]:
        outer = tk.Frame(parent, bg=UI_CARD, highlightbackground=UI_BORDER, highlightthickness=1, bd=0)
        inner = ttk.Frame(outer, style="Card.TFrame", padding=pad)
        inner.pack(fill=tk.BOTH, expand=True)
        if title:
            hdr = ttk.Frame(inner, style="Card.TFrame")
            hdr.pack(fill=tk.X, pady=(0, 6))
            ttk.Label(hdr, text=title, style="CardTitle.TLabel").pack(side=tk.LEFT)
            tk.Frame(inner, bg=UI_DIVIDER, height=1).pack(fill=tk.X, pady=(0, 8))
        return outer, inner

    # ======================== 主框架布局 ========================

    def _build_ui(self) -> None:
        container = ttk.Frame(self.root, style="App.TFrame", padding=(14, 10, 14, 12))
        container.pack(fill=tk.BOTH, expand=True)

        # 0. 全局顶部标题栏
        header = ttk.Frame(container, style="App.TFrame")
        header.pack(fill=tk.X, pady=(0, 8))

        title_box = ttk.Frame(header, style="App.TFrame")
        title_box.pack(side=tk.LEFT)
        tk.Label(title_box, text="LLC 数控电源控制台", bg=UI_BG, fg=UI_TEXT, font=(FONT_UI, 14, "bold")).pack(
            side=tk.LEFT
        )
        tk.Label(
            title_box, text="  Binary Protocol v1.0 · Serial / BLE", bg=UI_BG, fg=UI_MUTED, font=(FONT_MONO, 9)
        ).pack(side=tk.LEFT, pady=(4, 0))

        self.status_pill = tk.Frame(header, bg="#E2E8F0", padx=10, pady=4)
        self.status_pill.pack(side=tk.RIGHT)
        self.status_dot = tk.Label(self.status_pill, text="●", bg="#E2E8F0", fg="#64748B", font=(FONT_UI, 9))
        self.status_dot.pack(side=tk.LEFT, padx=(0, 5))
        self.conn_status = tk.StringVar(value="未连接")
        self.status_lbl = tk.Label(
            self.status_pill, textvariable=self.conn_status, bg="#E2E8F0", fg="#475569", font=(FONT_UI, 9, "bold")
        )
        self.status_lbl.pack(side=tk.LEFT)

        # 1. 全局共享连接工具栏
        conn_card, conn = self._make_card(container, pad=9)
        conn_card.pack(fill=tk.X, pady=(0, 10))

        ttk.Radiobutton(
            conn, text="有线串口", variable=self.transport_mode, value="serial",
            style="Card.TRadiobutton", command=self._on_mode_change,
        ).pack(side=tk.LEFT, padx=(0, 8))
        ttk.Radiobutton(
            conn, text="蓝牙 BLE", variable=self.transport_mode, value="ble",
            style="Card.TRadiobutton", command=self._on_mode_change,
        ).pack(side=tk.LEFT, padx=(0, 12))

        self.target_var = tk.StringVar()
        self.target_combo = ttk.Combobox(conn, textvariable=self.target_var, width=36, state="readonly")
        self.target_combo.pack(side=tk.LEFT, padx=(0, 8), fill=tk.X, expand=True)

        self.btn_scan = ttk.Button(conn, text="刷新串口", width=9, command=self._on_scan_click)
        self.btn_scan.pack(side=tk.LEFT, padx=3)
        self.btn_conn = ttk.Button(conn, text="连接", width=9, style="Primary.TButton", command=self._toggle_connect)
        self.btn_conn.pack(side=tk.LEFT, padx=(3, 10))

        tk.Frame(conn, bg=UI_DIVIDER, width=1, height=22).pack(side=tk.LEFT, padx=(0, 10))
        ttk.Button(conn, text="查遥测", width=7, command=lambda: self._send_cmd(CMD_GET_TELEMETRY)).pack(
            side=tk.LEFT, padx=2
        )
        ttk.Button(
            conn, text="设备诊断", width=8, command=lambda: self._send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO]))
        ).pack(side=tk.LEFT, padx=2)

        # 2. 双标签页 Notebook
        self.notebook = ttk.Notebook(container)
        self.notebook.pack(fill=tk.BOTH, expand=True)

        self.tab_main = ttk.Frame(self.notebook, style="App.TFrame", padding=(0, 10, 0, 0))
        self.tab_debug = ttk.Frame(self.notebook, style="App.TFrame", padding=(0, 10, 0, 0))
        self.notebook.add(self.tab_main, text="  ⚡ 电源监控与控制  ")
        self.notebook.add(self.tab_debug, text="  🛠 串口/蓝牙通信调试  ")

        self._build_main_tab(self.tab_main)
        self._build_debug_tab(self.tab_debug)

    # ======================== Tab 1: 电源监控与控制 ========================

    def _build_main_tab(self, parent: ttk.Frame) -> None:
        # 4 列实时遥测 KPI 卡片
        kpi_row = ttk.Frame(parent, style="App.TFrame")
        kpi_row.pack(fill=tk.X, pady=(0, 8))

        self.var_vout = tk.StringVar(value="--.--")
        self.var_iout = tk.StringVar(value="--.--")
        self.var_pwr = tk.StringVar(value="---.-")
        self.var_state = tk.StringVar(value="STANDBY")
        self.state_val_label: tk.Label | None = None

        kpi_specs = [
            ("实测输出电压", self.var_vout, "V", UI_SUCCESS),
            ("实测输出电流", self.var_iout, "A", UI_PRIMARY),
            ("实时输出功率", self.var_pwr, "W", UI_WARN),
            ("电源运行状态", self.var_state, "", UI_TEXT),
        ]
        for col, (label_txt, var, unit, accent) in enumerate(kpi_specs):
            kpi_row.columnconfigure(col, weight=1, uniform="kpi")
            card = tk.Frame(kpi_row, bg=UI_CARD, highlightbackground=UI_BORDER, highlightthickness=1)
            card.grid(row=0, column=col, sticky="ew", padx=(0, 8) if col < 3 else (0, 0))

            tk.Frame(card, bg=accent, height=3).pack(fill=tk.X)
            body = tk.Frame(card, bg=UI_CARD, padx=14, pady=10)
            body.pack(fill=tk.BOTH, expand=True)

            tk.Label(body, text=label_txt, bg=UI_CARD, fg=UI_MUTED, font=(FONT_UI, 9)).pack(anchor=tk.W)
            val_row = tk.Frame(body, bg=UI_CARD)
            val_row.pack(anchor=tk.W, pady=(2, 0))
            val_lbl = tk.Label(val_row, textvariable=var, bg=UI_CARD, fg=accent, font=(FONT_MONO, 21, "bold"))
            val_lbl.pack(side=tk.LEFT)
            if col == 3:
                self.state_val_label = val_lbl
            if unit:
                tk.Label(val_row, text=f" {unit}", bg=UI_CARD, fg=UI_MUTED, font=(FONT_MONO, 12, "bold")).pack(
                    side=tk.LEFT, pady=(6, 0)
                )

        # 状态信息条
        strip_card, strip = self._make_card(parent, pad=8)
        strip_card.pack(fill=tk.X, pady=(0, 10))

        self.var_mode = tk.StringVar(value="CV 恒压")
        self.var_fault = tk.StringVar(value="系统正常")
        self.var_temp = tk.StringVar(value="TA --.-°C  |  TB --.-°C")
        self.var_fan = tk.StringVar(value="风扇 --% (AUTO)")
        self.var_dac = tk.StringVar(value="DAC_CV -.---- V   DAC_CC -.---- V")

        self.mode_badge = tk.Label(
            strip, textvariable=self.var_mode, bg=UI_INFO_BG, fg=UI_PRIMARY,
            font=(FONT_UI, 9, "bold"), padx=8, pady=2,
        )
        self.mode_badge.pack(side=tk.LEFT, padx=(0, 8))

        self.fault_badge = tk.Label(
            strip, textvariable=self.var_fault, bg=UI_SUCCESS_BG, fg=UI_SUCCESS,
            font=(FONT_UI, 9, "bold"), padx=8, pady=2,
        )
        self.fault_badge.pack(side=tk.LEFT, padx=(0, 14))

        tk.Label(strip, textvariable=self.var_temp, bg=UI_CARD, fg=UI_TEXT, font=(FONT_MONO, 9)).pack(
            side=tk.LEFT, padx=(0, 14)
        )
        tk.Label(strip, textvariable=self.var_fan, bg=UI_CARD, fg=UI_TEXT, font=(FONT_MONO, 9)).pack(
            side=tk.LEFT, padx=(0, 14)
        )
        tk.Label(strip, textvariable=self.var_dac, bg=UI_CARD, fg=UI_MUTED, font=(FONT_MONO, 9)).pack(side=tk.RIGHT)

        # 中部双栏控制卡片
        mid = ttk.Frame(parent, style="App.TFrame")
        mid.pack(fill=tk.X, pady=(0, 10))
        mid.columnconfigure(0, weight=3)
        mid.columnconfigure(1, weight=2)

        left_card, left = self._make_card(mid, title="电源输出控制与 DAC 调节", pad=12)
        left_card.grid(row=0, column=0, sticky="nsew", padx=(0, 10))

        pwr_row = ttk.Frame(left, style="Card.TFrame")
        pwr_row.pack(fill=tk.X, pady=(0, 10))
        ttk.Button(
            pwr_row, text="▶ 开启输出 (ON)", style="Success.TButton",
            command=lambda: self._send_cmd(CMD_SET_POWER, b"\x01"),
        ).pack(side=tk.LEFT, padx=(0, 8))
        ttk.Button(
            pwr_row, text="■ 关闭输出 (OFF)", style="Danger.TButton",
            command=lambda: self._send_cmd(CMD_SET_POWER, b"\x00"),
        ).pack(side=tk.LEFT, padx=(0, 12))
        ttk.Button(
            pwr_row, text="清除故障", command=lambda: self._send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_CLEAR_FAULT]))
        ).pack(side=tk.LEFT, padx=(0, 6))
        ttk.Button(
            pwr_row, text="电流校零", command=lambda: self._send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_CAL_ZERO]))
        ).pack(side=tk.LEFT)

        vi_grid = ttk.Frame(left, style="Card.TFrame")
        vi_grid.pack(fill=tk.X, pady=(2, 6))
        vi_grid.columnconfigure(1, weight=1)

        self.set_v_var = tk.DoubleVar(value=48.00)
        self.set_v_txt = tk.StringVar(value="48.00")
        ttk.Label(vi_grid, text="目标电压 (V)", style="Card.TLabel").grid(row=0, column=0, sticky=tk.W, padx=(0, 8))
        self.v_scale = ttk.Scale(
            vi_grid, from_=self.vout_min_v, to=self.vout_max_v, variable=self.set_v_var,
            command=lambda v: self.set_v_txt.set(f"{float(v):.2f}"),
        )
        self.v_scale.grid(row=0, column=1, sticky="ew", padx=(0, 8))
        ttk.Entry(vi_grid, textvariable=self.set_v_txt, width=8, font=(FONT_MONO, 10), justify=tk.RIGHT).grid(
            row=0, column=2, padx=(0, 8)
        )
        ttk.Button(vi_grid, text="下发 VOUT", style="Primary.TButton", width=10, command=self._apply_vout).grid(
            row=0, column=3
        )

        self.set_i_var = tk.DoubleVar(value=5.00)
        self.set_i_txt = tk.StringVar(value="5.00")
        ttk.Label(vi_grid, text="限流电流 (A)", style="Card.TLabel").grid(
            row=1, column=0, sticky=tk.W, padx=(0, 8), pady=(8, 0)
        )
        self.i_scale = ttk.Scale(
            vi_grid, from_=0.20, to=self.iout_max_a, variable=self.set_i_var,
            command=lambda v: self.set_i_txt.set(f"{float(v):.2f}"),
        )
        self.i_scale.grid(row=1, column=1, sticky="ew", padx=(0, 8), pady=(8, 0))
        ttk.Entry(vi_grid, textvariable=self.set_i_txt, width=8, font=(FONT_MONO, 10), justify=tk.RIGHT).grid(
            row=1, column=2, padx=(0, 8), pady=(8, 0)
        )
        ttk.Button(vi_grid, text="下发 IOUT", style="Primary.TButton", width=10, command=self._apply_iout).grid(
            row=1, column=3, pady=(8, 0)
        )

        tk.Frame(left, bg=UI_DIVIDER, height=1).pack(fill=tk.X, pady=10)

        dac_row = ttk.Frame(left, style="Card.TFrame")
        dac_row.pack(fill=tk.X)
        self.dac_cv_var = tk.StringVar(value="2.5000")
        self.dac_cc_var = tk.StringVar(value="0.0000")
        ttk.Label(dac_row, text="底层 DAC_CV (V)", style="Muted.TLabel").pack(side=tk.LEFT)
        ttk.Entry(dac_row, textvariable=self.dac_cv_var, width=8, font=(FONT_MONO, 9), justify=tk.RIGHT).pack(
            side=tk.LEFT, padx=(6, 4)
        )
        ttk.Button(dac_row, text="设 CV", width=6, command=lambda: self._apply_dac(cv_only=True)).pack(
            side=tk.LEFT, padx=(0, 14)
        )
        ttk.Label(dac_row, text="DAC_CC (V)", style="Muted.TLabel").pack(side=tk.LEFT)
        ttk.Entry(dac_row, textvariable=self.dac_cc_var, width=8, font=(FONT_MONO, 9), justify=tk.RIGHT).pack(
            side=tk.LEFT, padx=(6, 4)
        )
        ttk.Button(dac_row, text="设 CC", width=6, command=lambda: self._apply_dac(cc_only=True)).pack(side=tk.LEFT)

        right_card, right = self._make_card(mid, title="散热风扇与在线参数标定", pad=12)
        right_card.grid(row=0, column=1, sticky="nsew")

        fan_hdr = ttk.Frame(right, style="Card.TFrame")
        fan_hdr.pack(fill=tk.X, pady=(0, 6))
        ttk.Label(fan_hdr, text="风扇占空比 (25 kHz PWM)", style="Muted.TLabel").pack(side=tk.LEFT)
        self.fan_pct_lbl = tk.StringVar(value="50%")
        tk.Label(fan_hdr, textvariable=self.fan_pct_lbl, bg=UI_CARD, fg=UI_PRIMARY, font=(FONT_MONO, 10, "bold")).pack(
            side=tk.RIGHT
        )

        fan_row = ttk.Frame(right, style="Card.TFrame")
        fan_row.pack(fill=tk.X, pady=(0, 4))
        self.fan_duty_var = tk.IntVar(value=50)
        ttk.Button(
            fan_row, text="自动温控", width=9, command=lambda: self._send_cmd(CMD_SET_FAN, bytes([0, 0]))
        ).pack(side=tk.LEFT, padx=(0, 6))
        ttk.Scale(
            fan_row, from_=0, to=100, variable=self.fan_duty_var,
            command=lambda v: self.fan_pct_lbl.set(f"{int(float(v))}%"),
        ).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=4)
        ttk.Button(
            fan_row, text="设手动", width=7,
            command=lambda: self._send_cmd(CMD_SET_FAN, bytes([1, int(self.fan_duty_var.get())])),
        ).pack(side=tk.LEFT, padx=(6, 0))

        tk.Frame(right, bg=UI_DIVIDER, height=1).pack(fill=tk.X, pady=10)

        ttk.Label(right, text="运行期参数读写 (PARAM_GET / SET)", style="Muted.TLabel").pack(anchor=tk.W, pady=(0, 6))
        self.param_name_var = tk.StringVar(value=PARAMS[0][1])
        self.param_combo = ttk.Combobox(
            right, textvariable=self.param_name_var, values=[p[1] for p in PARAMS], state="readonly"
        )
        self.param_combo.pack(fill=tk.X, pady=(0, 8))
        self.param_combo.bind("<<ComboboxSelected>>", self._on_param_selected)

        param_row = ttk.Frame(right, style="Card.TFrame")
        param_row.pack(fill=tk.X)
        self.param_val_var = tk.StringVar(value=str(PARAMS[0][2]))
        ttk.Label(param_row, text="参数值", style="Card.TLabel").pack(side=tk.LEFT, padx=(0, 6))
        ttk.Entry(param_row, textvariable=self.param_val_var, width=10, font=(FONT_MONO, 10), justify=tk.RIGHT).pack(
            side=tk.LEFT, fill=tk.X, expand=True, padx=(0, 6)
        )
        ttk.Button(param_row, text="读取", width=6, command=self._read_param).pack(side=tk.LEFT, padx=2)
        ttk.Button(param_row, text="写入", width=6, style="Primary.TButton", command=self._write_param).pack(
            side=tk.LEFT, padx=(2, 0)
        )

        # 底部精简事件日志
        log_card, log_box = self._make_card(parent, pad=10)
        log_card.pack(fill=tk.BOTH, expand=True)

        log_hdr = ttk.Frame(log_box, style="Card.TFrame")
        log_hdr.pack(fill=tk.X, pady=(0, 6))
        ttk.Label(log_hdr, text="系统事件日志", style="CardTitle.TLabel").pack(side=tk.LEFT)
        self.var_stats = tk.StringVar(value="TX 0 · RX 0 · CRC_ERR 0")
        tk.Label(log_hdr, textvariable=self.var_stats, bg=UI_CARD, fg=UI_MUTED, font=(FONT_MONO, 9)).pack(
            side=tk.LEFT, padx=14
        )
        ttk.Button(log_hdr, text="清空", width=6, command=self._clear_main_log).pack(side=tk.RIGHT)

        self.log_text = self._create_terminal(log_box, height=6)

    # ======================== Tab 2: 串口/蓝牙通信调试 ========================

    def _build_debug_tab(self, parent: ttk.Frame) -> None:
        # 顶部两栏：左 = 基本协议快捷命令，右 = 自定义命令快捷槽
        top = ttk.Frame(parent, style="App.TFrame")
        top.pack(fill=tk.X, pady=(0, 10))
        top.columnconfigure(0, weight=2)
        top.columnconfigure(1, weight=3)

        # 左卡片：基本通信命令（2 列网格按钮）
        basic_card, basic = self._make_card(top, title="基本协议命令（v1.0 二进制帧一键发送）", pad=10)
        basic_card.grid(row=0, column=0, sticky="nsew", padx=(0, 10))

        basic_grid = ttk.Frame(basic, style="Card.TFrame")
        basic_grid.pack(fill=tk.BOTH, expand=True)
        basic_grid.columnconfigure(0, weight=1)
        basic_grid.columnconfigure(1, weight=1)

        basic_cmds: list[tuple[str, int, bytes]] = [
            ("0x01 查询遥测", CMD_GET_TELEMETRY, b""),
            ("0x06 设备诊断信息", CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO])),
            ("0x02 开启电源 (ON)", CMD_SET_POWER, b"\x01"),
            ("0x02 关闭电源 (OFF)", CMD_SET_POWER, b"\x00"),
            ("0x07 开启推送 (250ms)", CMD_SET_STREAM, struct.pack("<H", 250)),
            ("0x07 停止推送 (0ms)", CMD_SET_STREAM, struct.pack("<H", 0)),
            ("0x06 清除故障锁存", CMD_SYS_ACTION, bytes([SYS_ACT_CLEAR_FAULT])),
            ("0x06 电流空载校零", CMD_SYS_ACTION, bytes([SYS_ACT_CAL_ZERO])),
            ("0x05 风扇自动温控", CMD_SET_FAN, bytes([0, 0])),
            ("0x05 风扇手动 50%", CMD_SET_FAN, bytes([1, 50])),
        ]
        for idx, (label, cmd, payload) in enumerate(basic_cmds):
            r, c = divmod(idx, 2)
            ttk.Button(
                basic_grid,
                text=label,
                command=lambda _c=cmd, _p=payload: self._send_cmd(_c, _p),
            ).grid(row=r, column=c, sticky="ew", padx=3, pady=3)

        # 右卡片：可编辑自定义命令槽（支持 FRAME / HEX / ASCII）
        custom_card, custom = self._make_card(top, title="自定义命令槽（可随时编辑名称、模式与内容）", pad=10)
        custom_card.grid(row=0, column=1, sticky="nsew")

        slot_grid = ttk.Frame(custom, style="Card.TFrame")
        slot_grid.pack(fill=tk.BOTH, expand=True)
        slot_grid.columnconfigure(2, weight=1)

        ttk.Label(slot_grid, text="名称", style="Muted.TLabel").grid(row=0, column=0, sticky=tk.W, padx=3)
        ttk.Label(slot_grid, text="模式", style="Muted.TLabel").grid(row=0, column=1, sticky=tk.W, padx=3)
        ttk.Label(slot_grid, text="数据内容（FRAME填 CMD PAYLOAD / HEX填原始字节 / ASCII填文本）", style="Muted.TLabel").grid(
            row=0, column=2, sticky=tk.W, padx=3
        )

        self.custom_slots.clear()
        for idx, (name, mode, data_str) in enumerate(DEFAULT_CUSTOM_CMDS, start=1):
            v_name = tk.StringVar(value=name)
            v_mode = tk.StringVar(value=mode)
            v_data = tk.StringVar(value=data_str)
            self.custom_slots.append((v_name, v_mode, v_data))

            ttk.Entry(slot_grid, textvariable=v_name, width=14).grid(row=idx, column=0, sticky="ew", padx=3, pady=2)
            ttk.Combobox(
                slot_grid, textvariable=v_mode, values=["FRAME", "HEX", "ASCII"], state="readonly", width=7
            ).grid(row=idx, column=1, padx=3, pady=2)
            ttk.Entry(slot_grid, textvariable=v_data, font=(FONT_MONO, 9)).grid(
                row=idx, column=2, sticky="ew", padx=3, pady=2
            )
            ttk.Button(
                slot_grid,
                text="发送",
                width=6,
                style="Primary.TButton",
                command=lambda _m=v_mode, _d=v_data: self._send_custom_payload(_m.get(), _d.get()),
            ).grid(row=idx, column=3, padx=(4, 0), pady=2)

        # 中部：自由输入发送区 + 定时循环发送
        send_card, send_box = self._make_card(parent, pad=10)
        send_card.pack(fill=tk.X, pady=(0, 10))

        row1 = ttk.Frame(send_box, style="Card.TFrame")
        row1.pack(fill=tk.X, pady=(0, 6))
        ttk.Label(row1, text="自由发送", style="CardTitle.TLabel").pack(side=tk.LEFT, padx=(0, 10))
        for val, txt in [("FRAME", "自动封帧(CMD+DATA)"), ("HEX", "原始 Hex"), ("ASCII", "ASCII 文本")]:
            ttk.Radiobutton(
                row1, text=txt, variable=self.dbg_send_mode, value=val, style="Card.TRadiobutton"
            ).pack(side=tk.LEFT, padx=(0, 10))
        ttk.Checkbutton(
            row1, text="ASCII 追加 \\r\\n", variable=self.dbg_append_crlf, style="Card.TCheckbutton"
        ).pack(side=tk.LEFT, padx=(4, 14))

        ttk.Checkbutton(
            row1, text="定时循环发送", variable=self.dbg_repeat_en, style="Card.TCheckbutton",
            command=self._toggle_repeat_send,
        ).pack(side=tk.LEFT)
        ttk.Entry(row1, textvariable=self.dbg_repeat_ms, width=6, font=(FONT_MONO, 9), justify=tk.RIGHT).pack(
            side=tk.LEFT, padx=4
        )
        ttk.Label(row1, text="ms", style="Muted.TLabel").pack(side=tk.LEFT)

        row2 = ttk.Frame(send_box, style="Card.TFrame")
        row2.pack(fill=tk.X)
        self.dbg_input_var = tk.StringVar(value="01")
        inp = ttk.Entry(row2, textvariable=self.dbg_input_var, font=(FONT_MONO, 10))
        inp.pack(side=tk.LEFT, fill=tk.X, expand=True, padx=(0, 8))
        inp.bind("<Return>", lambda _e: self._send_custom_payload(self.dbg_send_mode.get(), self.dbg_input_var.get()))
        ttk.Button(
            row2, text="发送数据", style="Primary.TButton", width=10,
            command=lambda: self._send_custom_payload(self.dbg_send_mode.get(), self.dbg_input_var.get()),
        ).pack(side=tk.LEFT)

        # 底部：原始收发监视终端
        mon_card, mon_box = self._make_card(parent, pad=10)
        mon_card.pack(fill=tk.BOTH, expand=True)

        mon_hdr = ttk.Frame(mon_box, style="Card.TFrame")
        mon_hdr.pack(fill=tk.X, pady=(0, 6))
        ttk.Label(mon_hdr, text="原始收发监视器 (Raw TX / RX)", style="CardTitle.TLabel").pack(side=tk.LEFT, padx=(0, 12))
        for val, txt in [("HEX", "Hex"), ("ASCII", "ASCII"), ("BOTH", "Hex + ASCII")]:
            ttk.Radiobutton(
                mon_hdr, text=txt, variable=self.dbg_view_mode, value=val, style="Card.TRadiobutton"
            ).pack(side=tk.LEFT, padx=4)
        self.var_byte_stats = tk.StringVar(value="TX 0 B · RX 0 B")
        tk.Label(mon_hdr, textvariable=self.var_byte_stats, bg=UI_CARD, fg=UI_MUTED, font=(FONT_MONO, 9)).pack(
            side=tk.LEFT, padx=14
        )
        ttk.Button(mon_hdr, text="清空监视器", width=10, command=self._clear_debug_log).pack(side=tk.RIGHT)

        self.dbg_text = self._create_terminal(mon_box, height=8)

    def _create_terminal(self, parent: ttk.Frame, height: int) -> tk.Text:
        wrap = tk.Frame(parent, bg=UI_TERM_BG, bd=0)
        wrap.pack(fill=tk.BOTH, expand=True)
        txt = tk.Text(
            wrap,
            height=height,
            bg=UI_TERM_BG,
            fg=UI_TERM_FG,
            insertbackground="#FFFFFF",
            font=(FONT_MONO, 9),
            relief=tk.FLAT,
            padx=8,
            pady=6,
            state=tk.DISABLED,
        )
        scroll = ttk.Scrollbar(wrap, orient=tk.VERTICAL, command=txt.yview)
        txt.configure(yscrollcommand=scroll.set)
        scroll.pack(side=tk.RIGHT, fill=tk.Y)
        txt.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)

        txt.tag_configure("ts", foreground="#64748B")
        txt.tag_configure("info", foreground="#E2E8F0")
        txt.tag_configure("ok", foreground="#34D399")
        txt.tag_configure("tx", foreground="#60A5FA")
        txt.tag_configure("rx", foreground="#A78BFA")
        txt.tag_configure("err", foreground="#F87171")
        return txt

    # ======================== 窗口自适应与状态辅助 ========================

    def _fit_window_to_dpi(self) -> None:
        self.root.update_idletasks()
        req_w = self.root.winfo_reqwidth()
        req_h = self.root.winfo_reqheight()
        scr_w = self.root.winfo_screenwidth()
        scr_h = self.root.winfo_screenheight()

        w = min(max(req_w + 24, 1040), int(scr_w * 0.94))
        h = min(max(req_h + 24, 780), int(scr_h * 0.90))
        x = max(0, (scr_w - w) // 2)
        y = max(0, (scr_h - h) // 2 - 16)
        self.root.geometry(f"{w}x{h}+{x}+{y}")
        self.root.minsize(min(req_w, int(scr_w * 0.90)), min(req_h, int(scr_h * 0.85)))

    def _set_conn_badge(self, connected: bool, text: str) -> None:
        self.conn_status.set(text)
        bg = UI_SUCCESS_BG if connected else "#E2E8F0"
        fg = UI_SUCCESS if connected else "#475569"
        dot_fg = UI_SUCCESS if connected else "#94A3B8"
        self.status_pill.configure(bg=bg)
        self.status_dot.configure(bg=bg, fg=dot_fg)
        self.status_lbl.configure(bg=bg, fg=fg)

    def _on_param_selected(self, _evt: object = None) -> None:
        name = self.param_name_var.get()
        for _pid, pname, default_val in PARAMS:
            if pname == name:
                self.param_val_var.set(str(default_val))
                break

    # ======================== 连接管理 ========================

    def _is_connected(self) -> bool:
        if self.transport_mode.get() == "ble":
            return self.ble is not None and self.ble.is_connected
        return self.ser is not None and self.ser.is_open

    def _on_mode_change(self) -> None:
        if self._is_connected():
            self._disconnect()
        self.target_var.set("")
        self.target_combo["values"] = []
        if self.transport_mode.get() == "ble":
            self.btn_scan.configure(text="扫描蓝牙")
            if not BLE_AVAILABLE:
                self._log("未安装 bleak，请运行: pip install bleak", "err")
            else:
                self._on_scan_click()
        else:
            self.btn_scan.configure(text="刷新串口")
            self._refresh_ports()

    def _on_scan_click(self) -> None:
        if self.transport_mode.get() == "ble":
            if not BLE_AVAILABLE or self.ble is None:
                messagebox.showwarning("缺少依赖", "当前环境未安装 bleak，请安装后重启上位机。")
                return
            self.btn_scan.configure(state=tk.DISABLED, text="扫描中...")
            self._log("正在扫描周围 BLE 蓝牙设备 (3秒)...")
            self.ble.scan_async(timeout=3.0)
        else:
            self._refresh_ports()

    def _refresh_ports(self) -> None:
        ports = [f"{p.device} - {p.description}" for p in serial.tools.list_ports.comports()]
        self.target_combo["values"] = ports
        if ports:
            self.target_var.set(ports[0])

    def _toggle_connect(self) -> None:
        if self._is_connected():
            self._disconnect()
        else:
            self._connect()

    def _connect(self) -> None:
        sel = self.target_var.get().strip()
        if not sel:
            messagebox.showwarning("提示", "请先选择目标端口或蓝牙设备")
            return

        self.parser.reset()
        if self.transport_mode.get() == "ble":
            if self.ble is None:
                return
            mac = self.ble_devices.get(sel)
            if not mac:
                messagebox.showwarning("提示", "请先扫描并选择一个 BLE 设备")
                return
            self.btn_conn.configure(state=tk.DISABLED, text="连接中...")
            self._log(f"正在连接 BLE 设备 {sel} ...")
            self.ble.connect_async(mac)
        else:
            dev = sel.split(" - ", 1)[0]
            try:
                self.ser = serial.Serial(dev, baudrate=115200, timeout=0.05)
            except Exception as exc:
                messagebox.showerror("连接失败", str(exc))
                return
            self.rx_stop.clear()
            self.rx_thread = threading.Thread(target=self._serial_rx_worker, daemon=True)
            self.rx_thread.start()
            self.btn_conn.configure(text="断开")
            self._set_conn_badge(True, f"串口已连 · {dev}")
            self._log(f"已打开串口 {dev} @ 115200", "ok")
            self._send_cmd(CMD_SET_STREAM, struct.pack("<H", 250))
            self._send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO]))

    def _disconnect(self) -> None:
        self._stop_repeat_send()
        if self.ser and self.ser.is_open:
            try:
                self._send_cmd(CMD_SET_STREAM, struct.pack("<H", 0))
            except Exception:
                pass
            self.rx_stop.set()
            if self.rx_thread and self.rx_thread.is_alive():
                self.rx_thread.join(timeout=0.3)
            try:
                self.ser.close()
            except Exception:
                pass
            self.ser = None

        if self.ble and self.ble.is_connected:
            self.ble.disconnect_async()

        self.btn_conn.configure(state=tk.NORMAL, text="连接")
        self._set_conn_badge(False, "未连接")
        self._log("连接已断开")

    def _serial_rx_worker(self) -> None:
        while not self.rx_stop.is_set() and self.ser and self.ser.is_open:
            try:
                chunk = self.ser.read(64)
                if chunk:
                    self.rx_queue.put(("raw", chunk))
            except Exception as exc:
                self.rx_queue.put(("serial_err", str(exc)))
                break

    # ======================== 统一收发与调试发送 ========================

    def _send_raw_bytes(self, raw: bytes) -> bool:
        if not self._is_connected():
            self._log("未连接设备，无法发送", "err")
            self._dbg_log("未连接设备，无法发送", "err")
            return False
        try:
            if self.transport_mode.get() == "ble":
                assert self.ble is not None
                self.ble.send_async(raw)
            else:
                assert self.ser is not None
                self.ser.write(raw)
            self.tx_count += 1
            self.tx_bytes += len(raw)
            self._update_stats()
            self._dbg_log_bytes("TX", raw, "tx")
            return True
        except Exception as exc:
            self._log(f"发送失败: {exc}", "err")
            return False

    def _send_cmd(self, cmd: int, payload: bytes = b"") -> bool:
        return self._send_raw_bytes(pack_frame(cmd, payload))

    def _build_custom_bytes(self, mode: str, text: str) -> bytes | None:
        s = text.strip()
        if not s:
            return None
        if mode == "ASCII":
            data = s.encode("utf-8")
            if self.dbg_append_crlf.get():
                data += b"\r\n"
            return data
        try:
            raw = bytes.fromhex(s.replace(",", " "))
        except ValueError:
            messagebox.showwarning("格式错误", f"非法十六进制内容: {s}")
            return None
        if mode == "FRAME":
            if len(raw) < 1 or len(raw) > (1 + MAX_PAYLOAD):
                messagebox.showwarning("长度错误", "自动封帧模式下需输入 1~15 字节: CMD [PAYLOAD]")
                return None
            return pack_frame(raw[0], raw[1:])
        return raw

    def _send_custom_payload(self, mode: str, text: str) -> None:
        raw = self._build_custom_bytes(mode, text)
        if raw is not None:
            self._send_raw_bytes(raw)

    def _toggle_repeat_send(self) -> None:
        if self.dbg_repeat_en.get():
            self._schedule_repeat_send()
        else:
            self._stop_repeat_send()

    def _schedule_repeat_send(self) -> None:
        if not self.dbg_repeat_en.get():
            return
        try:
            ms = max(50, min(60000, int(self.dbg_repeat_ms.get().strip())))
        except ValueError:
            ms = 500
            self.dbg_repeat_ms.set("500")
        if self._is_connected():
            raw = self._build_custom_bytes(self.dbg_send_mode.get(), self.dbg_input_var.get())
            if raw is not None:
                self._send_raw_bytes(raw)
        self._repeat_after_id = self.root.after(ms, self._schedule_repeat_send)

    def _stop_repeat_send(self) -> None:
        self.dbg_repeat_en.set(False)
        if self._repeat_after_id is not None:
            try:
                self.root.after_cancel(self._repeat_after_id)
            except Exception:
                pass
            self._repeat_after_id = None

    # ======================== 业务控制下发 ========================

    def _apply_vout(self) -> None:
        try:
            v = float(self.set_v_txt.get().strip())
        except ValueError:
            messagebox.showwarning("参数错误", "请输入合法的电压数值")
            return
        self.set_v_var.set(max(self.vout_min_v, min(self.vout_max_v, v)))
        self.set_v_txt.set(f"{v:.2f}")
        v_10mv = max(0, min(65534, int(round(v * 100))))
        self._send_cmd(CMD_SET_VI_TARGET, struct.pack("<HH", v_10mv, 0xFFFF))

    def _apply_iout(self) -> None:
        try:
            i = float(self.set_i_txt.get().strip())
        except ValueError:
            messagebox.showwarning("参数错误", "请输入合法的电流数值")
            return
        self.set_i_var.set(max(0.20, min(self.iout_max_a, i)))
        self.set_i_txt.set(f"{i:.2f}")
        i_10ma = max(0, min(65534, int(round(i * 100))))
        self._send_cmd(CMD_SET_VI_TARGET, struct.pack("<HH", 0xFFFF, i_10ma))

    def _apply_dac(self, cv_only: bool = False, cc_only: bool = False) -> None:
        cv_val = 0xFFFF
        cc_val = 0xFFFF
        try:
            if not cc_only:
                cv_val = max(0, min(25000, int(round(float(self.dac_cv_var.get()) * 10000))))
            if not cv_only:
                cc_val = max(0, min(25000, int(round(float(self.dac_cc_var.get()) * 10000))))
        except ValueError:
            messagebox.showwarning("参数错误", "请输入合法的 DAC 电压 (0 ~ 2.5000 V)")
            return
        self._send_cmd(CMD_SET_DAC_RAW, struct.pack("<HH", cv_val, cc_val))

    def _selected_param_id(self) -> int:
        name = self.param_name_var.get()
        for pid, pname, _ in PARAMS:
            if pname == name:
                return pid
        return PARAMS[0][0]

    def _read_param(self) -> None:
        self._send_cmd(CMD_PARAM_GET, bytes([self._selected_param_id()]))

    def _write_param(self) -> None:
        try:
            val = int(self.param_val_var.get().strip())
        except ValueError:
            messagebox.showwarning("参数错误", "请输入整数参数值")
            return
        self._send_cmd(CMD_PARAM_SET, struct.pack("<Bi", self._selected_param_id(), val))

    # ======================== 事件轮询与帧解析 ========================

    def _poll_rx_queue(self) -> None:
        try:
            while True:
                kind, data = self.rx_queue.get_nowait()
                if kind == "serial_err":
                    self._log(f"串口异常: {data}", "err")
                    self._disconnect()
                elif kind == "ble_scan_done":
                    assert isinstance(data, list)
                    self.btn_scan.configure(state=tk.NORMAL, text="扫描蓝牙")
                    self.ble_devices.clear()
                    labels = []
                    for name, mac, rssi in data:
                        lbl = f"{name} [{mac}] ({rssi}dBm)"
                        self.ble_devices[lbl] = mac
                        labels.append(lbl)
                    self.target_combo["values"] = labels
                    if labels:
                        self.target_var.set(labels[0])
                    self._log(f"BLE 扫描完成，发现 {len(labels)} 个设备", "ok")
                elif kind == "ble_connected":
                    assert isinstance(data, tuple)
                    addr, notify_u, write_u = data
                    self.btn_conn.configure(state=tk.NORMAL, text="断开")
                    self._set_conn_badge(True, f"BLE 已连 · {addr}")
                    self._log(f"BLE 连接成功! Notify={notify_u[-12:]} Write={write_u[-12:]}", "ok")
                    self._send_cmd(CMD_SET_STREAM, struct.pack("<H", 250))
                    self._send_cmd(CMD_SYS_ACTION, bytes([SYS_ACT_GET_INFO]))
                elif kind == "ble_disconnected":
                    self.btn_conn.configure(state=tk.NORMAL, text="连接")
                    self._set_conn_badge(False, "未连接")
                    self._log(f"BLE 设备已断开: {data}", "err")
                elif kind == "ble_err":
                    self.btn_scan.configure(state=tk.NORMAL, text="扫描蓝牙")
                    self.btn_conn.configure(state=tk.NORMAL, text="连接")
                    self._log(str(data), "err")
                elif kind == "raw":
                    assert isinstance(data, bytes)
                    self.rx_bytes += len(data)
                    self._dbg_log_bytes("RX", data, "rx")
                    for cmd, payload in self.parser.feed(data):
                        self.rx_count += 1
                        self._handle_rx_frame(cmd, payload)
                    self._update_stats()
        except queue.Empty:
            pass
        self.root.after(30, self._poll_rx_queue)

    def _handle_rx_frame(self, cmd: int, payload: bytes) -> None:
        if cmd == CMD_RESP_TELEMETRY and len(payload) == 14:
            v10, i10, dcv, dcc, ta, tb, flags, fan = struct.unpack("<HHHHhhBB", payload)
            vout = v10 / 100.0
            iout = i10 / 100.0
            self.var_vout.set(f"{vout:05.2f}")
            self.var_iout.set(f"{iout:05.2f}")
            self.var_pwr.set(f"{vout * iout:05.1f}")

            st = flags & 0x03
            self.var_state.set(STATE_NAMES.get(st, "UNKNOWN"))
            if self.state_val_label is not None:
                st_color = {0: UI_MUTED, 1: UI_WARN, 2: UI_SUCCESS, 3: UI_DANGER}.get(st, UI_TEXT)
                self.state_val_label.configure(fg=st_color)

            if flags & 0x40:
                self.var_mode.set("CC 限流")
                self.mode_badge.configure(bg=UI_WARN_BG, fg=UI_WARN)
            else:
                self.var_mode.set("CV 恒压")
                self.mode_badge.configure(bg=UI_INFO_BG, fg=UI_PRIMARY)

            flts = []
            if flags & 0x04:
                flts.append("OVP")
            if flags & 0x08:
                flts.append("OCP")
            if flags & 0x10:
                flts.append("OTP")
            if flts:
                self.var_fault.set(" / ".join(flts))
                self.fault_badge.configure(bg=UI_DANGER_BG, fg=UI_DANGER)
            else:
                self.var_fault.set("系统正常")
                self.fault_badge.configure(bg=UI_SUCCESS_BG, fg=UI_SUCCESS)

            ta_s = "ERR" if ta == -999 else f"{ta / 10.0:.1f}°C"
            tb_s = "ERR" if tb == -999 else f"{tb / 10.0:.1f}°C"
            self.var_temp.set(f"TA {ta_s}  |  TB {tb_s}")
            fan_mode = "MANUAL" if (flags & 0x20) else "AUTO"
            self.var_fan.set(f"风扇 {fan}% ({fan_mode})")
            self.var_dac.set(f"DAC_CV {dcv / 10000.0:.4f} V   DAC_CC {dcc / 10000.0:.4f} V")

        elif cmd == CMD_RESP_ACK and len(payload) == 2:
            req_cmd, err = payload[0], payload[1]
            tag = "ok" if err == 0 else "err"
            self._log(f"ACK cmd=0x{req_cmd:02X} -> {ERR_NAMES.get(err, str(err))}", tag)

        elif cmd == CMD_RESP_DEVICE_INFO and len(payload) == 14:
            pver, fver, vmin, vmax, imax, dcv_m, dcc_m, izero = struct.unpack("<BBHHHHHH", payload)
            self.vout_min_v = vmin / 100.0
            self.vout_max_v = vmax / 100.0
            self.iout_max_a = imax / 100.0
            self.v_scale.configure(from_=self.vout_min_v, to=self.vout_max_v)
            self.i_scale.configure(from_=0.20, to=self.iout_max_a)
            self._log(
                f"INFO: Proto=0x{pver:02X} FW=0x{fver:02X} "
                f"V=[{self.vout_min_v:.2f}~{self.vout_max_v:.2f}V] Imax={self.iout_max_a:.2f}A "
                f"回采CV={dcv_m}mV CC={dcc_m}mV Izero={izero}",
                "ok",
            )

        elif cmd == CMD_RESP_PARAM and len(payload) == 5:
            pid, val = struct.unpack("<Bi", payload)
            self.param_val_var.set(str(val))
            self._log(f"PARAM [0x{pid:02X}] = {val}", "ok")

    # ======================== 日志辅助 ========================

    def _update_stats(self) -> None:
        self.var_stats.set(f"TX {self.tx_count} · RX {self.rx_count} · CRC_ERR {self.parser.crc_errors}")
        self.var_byte_stats.set(f"TX {self.tx_bytes} B · RX {self.rx_bytes} B")

    def _append_term(self, widget: tk.Text, msg: str, tag: str) -> None:
        ts = datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3]
        widget.configure(state=tk.NORMAL)
        widget.insert(tk.END, f"[{ts}] ", "ts")
        widget.insert(tk.END, f"{msg}\n", tag)
        # 限制日志最大行数，防止长时间运行内存膨胀
        if int(widget.index("end-1c").split(".")[0]) > 800:
            widget.delete("1.0", "200.0")
        widget.see(tk.END)
        widget.configure(state=tk.DISABLED)

    def _log(self, msg: str, tag: str = "info") -> None:
        self._append_term(self.log_text, msg, tag)

    def _dbg_log(self, msg: str, tag: str = "info") -> None:
        self._append_term(self.dbg_text, msg, tag)

    def _dbg_log_bytes(self, direction: str, raw: bytes, tag: str) -> None:
        mode = self.dbg_view_mode.get()
        hex_s = raw.hex(" ").upper()
        asc_s = "".join(chr(b) if 32 <= b <= 126 else "." for b in raw)
        if mode == "HEX":
            body = hex_s
        elif mode == "ASCII":
            body = asc_s
        else:
            body = f"{hex_s}   |  {asc_s}"
        self._append_term(self.dbg_text, f"{direction} ({len(raw):2d}B): {body}", tag)

    def _clear_main_log(self) -> None:
        self.log_text.configure(state=tk.NORMAL)
        self.log_text.delete("1.0", tk.END)
        self.log_text.configure(state=tk.DISABLED)

    def _clear_debug_log(self) -> None:
        self.dbg_text.configure(state=tk.NORMAL)
        self.dbg_text.delete("1.0", tk.END)
        self.dbg_text.configure(state=tk.DISABLED)

    def _on_close(self) -> None:
        self._disconnect()
        if self.ble is not None:
            self.ble.shutdown()
        self.root.destroy()


if __name__ == "__main__":
    root = tk.Tk()
    LlcPowerHostApp(root)
    root.mainloop()
