#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LLC 数控电源上位机桌面入口 (FastAPI + WebSocket + React + PyWebView)

用法:
  python app.py              # 默认启动原生桌面窗口 (PyWebView)
  python app.py --web        # 仅启动 Web 服务并打开系统浏览器 (支持局域网手机/平板访问)
  python app.py --port 8765  # 指定端口
"""

from __future__ import annotations

import argparse
import ctypes
import socket
import sys
import threading
import time
import webbrowser
from pathlib import Path

if sys.platform == "win32":
    try:
        # Per-Monitor DPI Aware v2: prevents blurry bitmap scaling on 125%/150% Windows displays
        ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    except Exception:
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(2)
        except Exception:
            try:
                ctypes.windll.user32.SetProcessDPIAware()
            except Exception:
                pass

_ROOT = Path(__file__).resolve().parent
_VENV_SITE = _ROOT / ".venv" / "Lib" / "site-packages"
if _VENV_SITE.is_dir() and str(_VENV_SITE) not in sys.path:
    sys.path.insert(0, str(_VENV_SITE))

import uvicorn

from backend.server import FRONTEND_DIST, app as fastapi_app, mount_frontend


def _find_free_port(preferred: int = 8765) -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind(("127.0.0.1", preferred))
            return preferred
        except OSError:
            s.bind(("127.0.0.1", 0))
            return int(s.getsockname()[1])


def _wait_server_ready(host: str, port: int, timeout: float = 8.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.settimeout(0.2)
            if s.connect_ex((host, port)) == 0:
                return True
        time.sleep(0.1)
    return False


def main() -> None:
    parser = argparse.ArgumentParser(description="LLC 数控电源上位机 (WebView / Web)")
    parser.add_argument("--web", action="store_true", help="使用浏览器模式并允许局域网访问 (0.0.0.0)")
    parser.add_argument("--no-browser", action="store_true", help="与 --web 配合，不自动打开浏览器")
    parser.add_argument("--port", type=int, default=8765, help="本地服务端口 (默认 8765)")
    args = parser.parse_args()

    if not FRONTEND_DIST.is_dir():
        print(f"[ERROR] 未找到前端构建产物: {FRONTEND_DIST}")
        print("请先在 frontend 目录运行: npm install && npm run build")
        sys.exit(1)

    mount_frontend()

    if args.web:
        port = args.port
        url = f"http://127.0.0.1:{port}"
        print(f"[LLC Power Host] Web 模式已启动: {url} (局域网可通过本机 IP:{port} 访问)")
        if not args.no_browser:
            threading.Timer(0.8, lambda: webbrowser.open(url)).start()
        uvicorn.run(fastapi_app, host="0.0.0.0", port=port, log_level="warning")
        return

    port = _find_free_port(args.port)
    config = uvicorn.Config(fastapi_app, host="127.0.0.1", port=port, log_level="warning")
    server = uvicorn.Server(config)

    srv_thread = threading.Thread(target=server.run, daemon=True)
    srv_thread.start()

    if not _wait_server_ready("127.0.0.1", port):
        print("[ERROR] 本地后端服务启动超时")
        sys.exit(1)

    url = f"http://127.0.0.1:{port}"

    try:
        import webview

        webview.create_window(
            title="LLC 数控电源上位机 — Serial & BLE",
            url=url,
            width=1280,
            height=820,
            min_size=(1024, 680),
            background_color="#F6F8FC",
        )
        webview.start(gui="edgechromium")
    except Exception as exc:
        print(f"[WARN] PyWebView 启动失败 ({exc})，自动回退为浏览器打开: {url}")
        webbrowser.open(url)
        try:
            while srv_thread.is_alive():
                time.sleep(0.5)
        except KeyboardInterrupt:
            pass
    finally:
        server.should_exit = True
        srv_thread.join(timeout=2.0)


if __name__ == "__main__":
    main()
