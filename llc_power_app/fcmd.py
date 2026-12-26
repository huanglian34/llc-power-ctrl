#!/usr/bin/env python3
"""
LLC 数控电源上位机 Flutter 快捷命令工具 (fcmd.py)

用法:
  1) 交互式菜单:   python fcmd.py
  2) 快捷子命令:   python fcmd.py <cmd>
     例如:
       python fcmd.py win          # 运行 Windows 调试版
       python fcmd.py win-rel      # 运行 Windows Release 版
       python fcmd.py android      # 运行 Android 真机调试版
       python fcmd.py apk          # 编译 Android arm64 精简 APK
       python fcmd.py install      # 编译 arm64 APK 并直接安装到手机
       python fcmd.py build-win    # 编译 Windows Release
       python fcmd.py analyze      # 静态检查
       python fcmd.py test         # 运行测试
       python fcmd.py clean        # 清理并重新 pub get
       python fcmd.py devices      # 查看已连接设备
       python fcmd.py release      # 一键升版本号 + 提交 + 打 Tag 触发 GitHub 自动打包
       python fcmd.py gh           # 查看 GitHub Actions 打包进度
       python fcmd.py backup       # 按 .gitignore 排除构建/缓存文件生成干净备份压缩包
"""

from __future__ import annotations

import datetime
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent
REPO_DIR = APP_DIR.parent
PUBSPEC_PATH = APP_DIR / "pubspec.yaml"

# ANSI 颜色 (Windows 10/11 终端默认支持)
if os.name == "nt":
    os.system("")

C_RESET = "\033[0m"
C_BOLD = "\033[1m"
C_CYAN = "\033[96m"
C_GREEN = "\033[92m"
C_YELLOW = "\033[93m"
C_RED = "\033[91m"
C_DIM = "\033[90m"


def run_cmd(cmd: str, cwd: Path = APP_DIR) -> int:
    """运行命令并实时透传交互与输出 (支持 flutter run 的 r/R/q 快捷键)。"""
    print(f"\n{C_CYAN}▶ [{cwd.name}] {cmd}{C_RESET}")
    try:
        proc = subprocess.run(cmd, cwd=str(cwd), shell=True)
        if proc.returncode == 0:
            print(f"{C_GREEN}✔ 完成 (exit 0){C_RESET}")
        else:
            print(f"{C_RED}✘ 失败 (exit {proc.returncode}){C_RESET}")
        return proc.returncode
    except KeyboardInterrupt:
        print(f"\n{C_YELLOW}⚠ 已手动中断{C_RESET}")
        return 130


def run_chain(cmds: list[tuple[str, Path]]) -> int:
    for cmd, cwd in cmds:
        code = run_cmd(cmd, cwd)
        if code != 0:
            return code
    return 0


def read_pubspec_version() -> tuple[str, int]:
    text = PUBSPEC_PATH.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?", text, re.M)
    if not m:
        return ("1.0.0", 1)
    return (m.group(1), int(m.group(2) or "1"))


def write_pubspec_version(ver: str, build_num: int) -> None:
    text = PUBSPEC_PATH.read_text(encoding="utf-8")
    new_text, count = re.subn(
        r"^version:\s*[^\r\n]+",
        f"version: {ver}+{build_num}",
        text,
        count=1,
        flags=re.M,
    )
    if count != 1:
        raise RuntimeError("未能在 pubspec.yaml 中找到 version 字段")
    PUBSPEC_PATH.write_text(new_text, encoding="utf-8")


def show_apk_info() -> None:
    apk = APP_DIR / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
    if apk.exists():
        mb = apk.stat().st_size / (1024 * 1024)
        print(f"{C_GREEN}📦 APK 产物: {apk} ({mb:.2f} MB){C_RESET}")


def show_win_info() -> None:
    exe = APP_DIR / "build" / "windows" / "x64" / "runner" / "Release" / "llc_power_app.exe"
    if exe.exists():
        print(f"{C_GREEN}📦 Windows 产物目录: {exe.parent}{C_RESET}")


def kill_running_windows_app() -> None:
    """关闭正在运行的旧 Windows 上位机进程，防止 LNK1168 文件占用报错。"""
    if os.name != "nt":
        return
    res = subprocess.run(
        ["taskkill", "/F", "/IM", "llc_power_app.exe"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if res.returncode == 0:
        print(f"{C_YELLOW}⚠ 检测到旧的 llc_power_app.exe 正在运行，已自动关闭以解除文件占用{C_RESET}")


# ==================== 具体动作 ====================

def act_run_win() -> int:
    kill_running_windows_app()
    return run_cmd("flutter run -d windows")


def act_run_win_rel() -> int:
    kill_running_windows_app()
    return run_cmd("flutter run -d windows --release")


def act_run_android() -> int:
    return run_cmd("flutter run -d android")


def act_build_apk_arm64() -> int:
    code = run_cmd("flutter build apk --release --target-platform android-arm64")
    if code == 0:
        show_apk_info()
    return code


def act_build_and_install_apk() -> int:
    code = act_build_apk_arm64()
    if code != 0:
        return code
    return run_cmd("flutter install --release")


def act_install_only() -> int:
    return run_cmd("flutter install --release")


def act_build_win() -> int:
    kill_running_windows_app()
    code = run_cmd("flutter build windows --release")
    if code == 0:
        show_win_info()
    return code


def act_analyze() -> int:
    return run_cmd("flutter analyze")


def act_test() -> int:
    return run_cmd("flutter test")


def act_format_fix() -> int:
    return run_chain([
        ("dart fix --apply", APP_DIR),
        ("dart format lib", APP_DIR),
        ("flutter analyze", APP_DIR),
    ])


def act_clean_pub() -> int:
    return run_chain([
        ("flutter clean", APP_DIR),
        ("flutter pub get", APP_DIR),
    ])


def act_pub_get() -> int:
    return run_cmd("flutter pub get")


def act_devices() -> int:
    return run_cmd("flutter devices")


def act_gh_status() -> int:
    return run_cmd("gh run list --limit 5", cwd=REPO_DIR)


def act_backup_zip() -> int:
    """按各级 .gitignore 规则自动排除构建产物/缓存，生成干净的源码备份 zip。"""
    cur_ver, _ = read_pubspec_version()
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    zip_name = f"{REPO_DIR.name}_backup_v{cur_ver}_{ts}.zip"
    out_zip = REPO_DIR.parent / zip_name

    print(f"\n{C_CYAN}▶ 正在按 .gitignore 规则扫描项目文件...{C_RESET}")
    proc = subprocess.run(
        ["git", "ls-files", "-co", "--exclude-standard", "-z"],
        cwd=str(REPO_DIR),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        print(f"{C_RED}✘ 扫描文件失败: {err}{C_RESET}")
        return proc.returncode

    rel_paths = [
        p for p in proc.stdout.decode("utf-8", errors="surrogateescape").split("\0") if p
    ]

    file_count = 0
    total_raw_bytes = 0
    try:
        with zipfile.ZipFile(
            out_zip, mode="w", compression=zipfile.ZIP_DEFLATED, compresslevel=6
        ) as zf:
            for rel in rel_paths:
                abs_path = REPO_DIR / rel
                if not abs_path.is_file():
                    continue
                arcname = f"{REPO_DIR.name}/{rel}"
                zf.write(abs_path, arcname=arcname)
                file_count += 1
                total_raw_bytes += abs_path.stat().st_size
    except Exception as e:
        if out_zip.exists():
            out_zip.unlink(missing_ok=True)
        print(f"{C_RED}✘ 打包失败: {e}{C_RESET}")
        return 1

    zip_mb = out_zip.stat().st_size / (1024 * 1024)
    raw_mb = total_raw_bytes / (1024 * 1024)
    print(f"{C_GREEN}✔ 备份完成！已按 .gitignore 自动排除构建缓存与 .git 目录{C_RESET}")
    print(f"{C_GREEN}📦 文件数: {file_count} 个 (原始 {raw_mb:.2f} MB → 压缩后 {zip_mb:.2f} MB){C_RESET}")
    print(f"{C_GREEN}📁 路径: {out_zip}{C_RESET}")
    return 0


def act_release(arg_ver: str | None = None) -> int:
    cur_ver, cur_build = read_pubspec_version()
    parts = [int(x) for x in cur_ver.split(".")]
    suggested = f"{parts[0]}.{parts[1]}.{parts[2] + 1}"

    print(f"\n{C_BOLD}当前版本: v{cur_ver}+{cur_build}{C_RESET}")
    if arg_ver:
        new_ver = arg_ver.lstrip("vV").strip()
    else:
        raw = input(f"请输入新版本号 (默认 {suggested}，输入 q 取消): ").strip()
        if raw.lower() == "q":
            return 0
        new_ver = (raw or suggested).lstrip("vV")

    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", new_ver):
        print(f"{C_RED}版本号格式错误，示例: 1.0.2{C_RESET}")
        return 1

    new_build = cur_build + 1
    note = input(f"更新说明 (默认 release v{new_ver}): ").strip() or f"release v{new_ver}"
    confirm = input(
        f"{C_YELLOW}确认升级为 v{new_ver}+{new_build} 并推送 Tag v{new_ver} 触发 GitHub 打包？[y/N]: {C_RESET}"
    ).strip().lower()
    if confirm != "y":
        print("已取消。")
        return 0

    write_pubspec_version(new_ver, new_build)
    print(f"{C_GREEN}已更新 pubspec.yaml -> {new_ver}+{new_build}{C_RESET}")

    tag = f"v{new_ver}"
    code = run_chain([
        ("flutter analyze", APP_DIR),
        ("git add -A", REPO_DIR),
        (f'git commit -m "chore: {note} ({tag})"', REPO_DIR),
        ("git push origin main", REPO_DIR),
        (f'git tag -a {tag} -m "{note}"', REPO_DIR),
        (f"git push origin {tag}", REPO_DIR),
        ("gh run list --limit 3", REPO_DIR),
    ])
    if code == 0:
        print(
            f"\n{C_GREEN}🎉 已触发 GitHub Actions 打包 {tag}！\n"
            f"查看进度: https://github.com/huanglian34/llc-power-ctrl/actions{C_RESET}"
        )
    return code


# ==================== 菜单与快捷映射 ====================

MENU: list[tuple[str, str, str, object]] = [
    ("1", "win", "运行 Windows 桌面端 (Debug 热重载)", act_run_win),
    ("2", "win-rel", "运行 Windows 桌面端 (Release 性能模式)", act_run_win_rel),
    ("3", "android", "运行 Android 真机 (Debug 热重载)", act_run_android),
    ("4", "apk", "打包 Android 精简 APK (arm64-v8a)", act_build_apk_arm64),
    ("5", "install", "打包 arm64 APK 并直接安装到手机", act_build_and_install_apk),
    ("6", "install-only", "直接安装上次编好的 APK 到手机", act_install_only),
    ("7", "build-win", "打包 Windows Release 桌面版", act_build_win),
    ("8", "analyze", "静态分析 (flutter analyze)", act_analyze),
    ("9", "test", "运行测试 (flutter test)", act_test),
    ("10", "fix", "自动修复 + 格式化 + 静态分析", act_format_fix),
    ("11", "pub", "同步依赖 (flutter pub get)", act_pub_get),
    ("12", "clean", "清理缓存并重新获取依赖 (clean + pub get)", act_clean_pub),
    ("13", "devices", "查看已连接设备 (flutter devices)", act_devices),
    ("14", "release", "一键发版到 GitHub (升版本 + 推 Tag 自动打包)", act_release),
    ("15", "gh", "查看 GitHub Actions 云端打包进度", act_gh_status),
    ("16", "backup", "按 .gitignore 排除无关文件并生成备份 ZIP", act_backup_zip),
]


def print_menu() -> None:
    cur_ver, cur_build = read_pubspec_version()
    print(f"\n{C_BOLD}{C_CYAN}══════════════════════════════════════════════════════{C_RESET}")
    print(f"{C_BOLD}  ⚡ LLC 数控电源上位机 · Flutter 快捷控制台 (v{cur_ver}+{cur_build}){C_RESET}")
    print(f"{C_CYAN}══════════════════════════════════════════════════════{C_RESET}")
    for num, alias, desc, _ in MENU:
        print(f"  {C_GREEN}{num:>2}{C_RESET}  {C_DIM}[{alias:<12}]{C_RESET}  {desc}")
    print(f"   {C_YELLOW}0{C_RESET}  {C_DIM}[{'quit':<12}]{C_RESET}  退出")
    print(f"{C_CYAN}──────────────────────────────────────────────────────{C_RESET}")


def main() -> int:
    # 支持直接传参: python fcmd.py win / python fcmd.py release 1.0.2
    if len(sys.argv) >= 2:
        key = sys.argv[1].strip().lower()
        if key in ("-h", "--help", "help"):
            print(__doc__)
            return 0
        if key == "release":
            return act_release(sys.argv[2] if len(sys.argv) >= 3 else None)
        for num, alias, _, fn in MENU:
            if key in (num, alias):
                return fn()  # type: ignore[operator]
        print(f"{C_RED}未知命令: {key}，运行 `python fcmd.py --help` 查看可用命令。{C_RESET}")
        return 1

    # 交互式菜单循环
    while True:
        print_menu()
        try:
            choice = input("请输入编号或快捷名: ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            print()
            return 0
        if choice in ("0", "q", "quit", "exit"):
            return 0
        if not choice:
            continue
        matched = False
        for num, alias, _, fn in MENU:
            if choice in (num, alias):
                fn()  # type: ignore[operator]
                matched = True
                break
        if not matched:
            print(f"{C_RED}无效输入: {choice}{C_RESET}")


if __name__ == "__main__":
    raise SystemExit(main())
