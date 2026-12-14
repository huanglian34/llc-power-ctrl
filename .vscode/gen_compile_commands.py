#!/usr/bin/env python3
"""
通用 Keil MDK (.uvprojx) -> compile_commands.json 生成脚本（支持 AC6 / AC5）。

特性：
  - 仅依赖 Python 标准库，可直接复制到任意 Keil 工程中使用
  - 自动探测 Keil 安装路径、AC6/AC5 编译器及版本、CPU 内核与 FPU
  - 支持全局 / 分组 / 单文件级 Define（含带空格引号宏）、IncludePath、MiscControls
  - 支持 Keil RTE / Software Pack（自动解析 TOOLS.INI 的 RTEPATH 与 .pdsc 头文件路径）
  - 支持 C++ 工程自动引入 AC6 libcxx 标准库路径

用法：
    python gen_compile_commands.py
    python gen_compile_commands.py --project DAC/MDK-ARM/DAC.uvprojx
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Optional

try:
    import winreg
except ImportError:
    winreg = None  # type: ignore[assignment]


def normalize_slash(path: Path | str) -> str:
    return str(path).replace("\\", "/")


def find_text(elem: Optional[ET.Element], path: str, default: str = "") -> str:
    if elem is None:
        return default
    node = elem.find(path)
    if node is None or node.text is None:
        return default
    return node.text.strip()


def resolve_keil_arm_dir(explicit_dir: Optional[str]) -> Optional[Path]:
    def is_valid_arm_dir(p: Path) -> bool:
        return (p / "ARMCLANG" / "include").is_dir() or (p / "ARMCC" / "include").is_dir()

    if explicit_dir:
        p = Path(explicit_dir).resolve()
        if is_valid_arm_dir(p):
            return p
        if is_valid_arm_dir(p / "ARM"):
            return (p / "ARM").resolve()

    # 1. Windows 注册表探测 Keil MDK
    if winreg is not None:
        reg_candidates = [
            (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Keil\Products\MDK"),
            (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Keil\Products\MDK"),
            (winreg.HKEY_CURRENT_USER, r"SOFTWARE\Keil\Products\MDK"),
        ]
        for hive, subkey in reg_candidates:
            try:
                with winreg.OpenKey(hive, subkey) as key:
                    val, _ = winreg.QueryValueEx(key, "Path")
                    if val:
                        p = Path(val)
                        if is_valid_arm_dir(p):
                            return p.resolve()
            except OSError:
                continue

    # 2. PATH 中的 armclang.exe / UV4.exe
    for exe_name in ("armclang.exe", "UV4.exe", "armclang"):
        exe = shutil.which(exe_name)
        if exe:
            exe_dir = Path(exe).resolve().parent
            for cand in (exe_dir.parent.parent, exe_dir.parent / "ARM"):
                if is_valid_arm_dir(cand):
                    return cand.resolve()

    # 3. 常见默认路径
    for cand_str in (r"C:\Keil_v5\ARM", r"D:\Keil_v5\ARM", r"C:\Program Files\Keil_v5\ARM"):
        cand = Path(cand_str)
        if is_valid_arm_dir(cand):
            return cand.resolve()

    return None


def resolve_pack_roots(arm_dir: Optional[Path]) -> list[Path]:
    """探测 Keil Pack 根目录（TOOLS.INI 的 RTEPATH、ARM/PACK、LOCALAPPDATA/Arm/Packs）。"""
    roots: list[Path] = []
    seen: set[str] = set()

    def add_root(p: Optional[Path]) -> None:
        if p is None or not p.is_dir():
            return
        key = str(p.resolve()).lower()
        if key not in seen:
            seen.add(key)
            roots.append(p.resolve())

    if arm_dir is not None:
        keil_root = arm_dir.parent
        tools_ini = keil_root / "TOOLS.INI"
        if tools_ini.is_file():
            try:
                text = tools_ini.read_text(encoding="utf-8", errors="ignore")
                m = re.search(r'^\s*RTEPATH\s*=\s*"?([^"\r\n]+)"?', text, re.MULTILINE)
                if m:
                    add_root(Path(m.group(1).strip()))
            except OSError:
                pass
        add_root(arm_dir / "PACK")
        add_root(keil_root)

    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        add_root(Path(local_app_data) / "Arm" / "Packs")

    return roots


def resolve_rel_path(base_dir: Path, raw_path: str) -> Optional[Path]:
    cleaned = raw_path.strip().strip('"')
    if not cleaned:
        return None
    p = Path(cleaned)
    if not p.is_absolute():
        p = base_dir / p
    return Path(os.path.normpath(str(p)))


def split_defines(define_str: str) -> list[str]:
    """
    拆分 Keil Define 字段，支持逗号/分号/空白分隔，
    同时正确保留带空格或逗号的引号宏（例如 APP_VER="v1.0 beta"）。
    """
    if not define_str or not define_str.strip():
        return []

    tokens: list[str] = []
    buf: list[str] = []
    quote: Optional[str] = None
    escaped = False

    for ch in define_str:
        if escaped:
            buf.append(ch)
            escaped = False
            continue
        if ch == "\\" and quote is not None:
            buf.append(ch)
            escaped = True
            continue
        if quote is not None:
            buf.append(ch)
            if ch == quote:
                quote = None
            continue
        if ch in ('"', "'"):
            quote = ch
            buf.append(ch)
            continue
        if ch in (",", ";") or ch.isspace():
            tok = "".join(buf).strip()
            if tok:
                tokens.append(f"-D{tok}")
            buf = []
        else:
            buf.append(ch)

    tok = "".join(buf).strip()
    if tok:
        tokens.append(f"-D{tok}")
    return tokens


def split_includes(include_str: str, base_dir: Path) -> list[str]:
    if not include_str:
        return []
    result: list[str] = []
    for raw in include_str.split(";"):
        resolved = resolve_rel_path(base_dir, raw)
        if resolved is not None:
            result.append(f"-I{normalize_slash(resolved)}")
    return result


def tokenize_args(arg_str: str) -> list[str]:
    """按空白拆分命令行参数，保留引号内容且不吞掉 Windows 反斜杠。"""
    if not arg_str or not arg_str.strip():
        return []

    tokens: list[str] = []
    buf: list[str] = []
    quote: Optional[str] = None

    for ch in arg_str:
        if quote is not None:
            if ch == quote:
                quote = None
            else:
                buf.append(ch)
            continue
        if ch in ('"', "'"):
            quote = ch
            continue
        if ch.isspace():
            if buf:
                tokens.append("".join(buf))
                buf = []
        else:
            buf.append(ch)

    if buf:
        tokens.append("".join(buf))
    return tokens


def parse_misc_controls(misc_str: str, base_dir: Path) -> list[str]:
    """
    从 Keil MiscControls 提取 clangd 兼容的参数（-D/-U/-I/-isystem/-include/-std/-f/-W 等），
    自动过滤掉 Keil 专有选项（如 --diag_suppress、--split_sections 等）。
    """
    raw_tokens = tokenize_args(misc_str)
    if not raw_tokens:
        return []

    result: list[str] = []
    i = 0
    while i < len(raw_tokens):
        tok = raw_tokens[i]

        # 带独立路径参数的选项：-I <dir> / -isystem <dir> / -include <file>
        if tok in ("-I", "-isystem", "-include") and i + 1 < len(raw_tokens):
            resolved = resolve_rel_path(base_dir, raw_tokens[i + 1])
            if resolved is not None:
                if tok == "-I":
                    result.append(f"-I{normalize_slash(resolved)}")
                else:
                    result.extend([tok, normalize_slash(resolved)])
            i += 2
            continue

        # 紧贴路径参数的 -I<dir>
        if tok.startswith("-I") and len(tok) > 2:
            resolved = resolve_rel_path(base_dir, tok[2:])
            if resolved is not None:
                result.append(f"-I{normalize_slash(resolved)}")
            i += 1
            continue

        # 独立宏参数：-D <macro> / -U <macro>
        if tok in ("-D", "-U") and i + 1 < len(raw_tokens):
            result.append(f"{tok}{raw_tokens[i + 1]}")
            i += 2
            continue

        # clang 兼容的单 token 选项
        if (
            tok.startswith(("-D", "-U", "-std=", "-W"))
            or tok
            in (
                "-fshort-enums",
                "-fno-short-enums",
                "-fshort-wchar",
                "-fno-short-wchar",
                "-fsigned-char",
                "-funsigned-char",
                "-fno-rtti",
                "-fno-exceptions",
                "-ffunction-sections",
                "-fdata-sections",
            )
        ):
            result.append(tok)

        i += 1

    return result


def collect_rte_flags(
    root: ET.Element,
    target_name: str,
    proj_dir: Path,
    pack_roots: list[Path],
) -> list[str]:
    """解析 Keil RTE 目录与 .uvprojx <RTE> 中启用的 Pack 组件头文件。"""
    flags: list[str] = []
    inc_seen: set[str] = set()

    def add_inc(p: Path) -> None:
        if not p.is_dir():
            return
        norm = normalize_slash(p.resolve())
        key = norm.lower()
        if key not in inc_seen:
            inc_seen.add(key)
            flags.append(f"-I{norm}")

    rte_node = root.find("RTE")
    rte_dir = proj_dir / "RTE"
    target_rte_dir = rte_dir / f"_{target_name}"

    has_rte = target_rte_dir.is_dir() or (
        rte_node is not None and rte_node.find("./components/component") is not None
    )
    if not has_rte:
        return flags

    if target_rte_dir.is_dir():
        flags.append("-D_RTE_")
        add_inc(target_rte_dir)

    if rte_node is None or not pack_roots:
        return flags

    # 解析所有绑定到当前 target 的 RTE component
    for comp in rte_node.findall("./components/component"):
        target_infos = comp.findall("./targetInfos/targetInfo")
        if target_infos and not any(
            (ti.attrib.get("name") == target_name and ti.attrib.get("excluded") != "1")
            for ti in target_infos
        ):
            continue

        pkg = comp.find("package")
        if pkg is None:
            continue
        vendor = pkg.attrib.get("vendor", "")
        name = pkg.attrib.get("name", "")
        version = pkg.attrib.get("version", "")
        if not vendor or not name:
            continue

        cclass = comp.attrib.get("Cclass", "")
        cgroup = comp.attrib.get("Cgroup", "")
        csub = comp.attrib.get("Csub", "")

        # 定位 Pack 目录（优先精确版本，其次最新版本）
        pack_dir: Optional[Path] = None
        for root_dir in pack_roots:
            exact = root_dir / vendor / name / version if version else None
            if exact is not None and exact.is_dir():
                pack_dir = exact
                break
            pkg_parent = root_dir / vendor / name
            if pkg_parent.is_dir():
                versions = sorted([d for d in pkg_parent.iterdir() if d.is_dir()], reverse=True)
                if versions:
                    pack_dir = versions[0]
                    break

        if pack_dir is None:
            continue

        # 解析 .pdsc 提取该 component 的 include / header 目录
        pdsc_path = pack_dir / f"{vendor}.{name}.pdsc"
        if not pdsc_path.is_file():
            pdscs = list(pack_dir.glob("*.pdsc"))
            pdsc_path = pdscs[0] if pdscs else None  # type: ignore[assignment]
        if pdsc_path is None or not pdsc_path.is_file():
            continue

        try:
            pdsc_root = ET.parse(pdsc_path).getroot()
        except ET.ParseError:
            continue

        for pcomp in pdsc_root.iter("component"):
            if pcomp.attrib.get("Cclass", "") != cclass or pcomp.attrib.get("Cgroup", "") != cgroup:
                continue
            if csub and pcomp.attrib.get("Csub", "") != csub:
                continue
            for fnode in pcomp.findall("./files/file"):
                cat = fnode.attrib.get("category", "")
                fname = fnode.attrib.get("name", "")
                if not fname:
                    continue
                if cat == "include":
                    add_inc(pack_dir / fname)
                elif cat == "header":
                    add_inc((pack_dir / fname).parent)

    return flags


def get_cpu_flags(ads_cpu_type: str, cpu_string: str, fpu_code: str) -> list[str]:
    raw_cpu = ads_cpu_type.strip().strip('"')
    if not raw_cpu:
        m = re.search(r'CPUTYPE\("([^"]+)"\)', cpu_string)
        if m:
            raw_cpu = m.group(1)

    low = raw_cpu.lower()
    cpu_map = [
        (r"cortex-m0\+", "cortex-m0plus"),
        (r"cortex-m0", "cortex-m0"),
        (r"cortex-m1", "cortex-m1"),
        (r"cortex-m3$", "cortex-m3"),
        (r"cortex-m4", "cortex-m4"),
        (r"cortex-m7", "cortex-m7"),
        (r"cortex-m23", "cortex-m23"),
        (r"cortex-m33", "cortex-m33"),
        (r"cortex-m55", "cortex-m55"),
        (r"cortex-m85", "cortex-m85"),
    ]
    mcpu = "cortex-m3"
    for pattern, name in cpu_map:
        if re.search(pattern, low):
            mcpu = name
            break

    flags = ["--target=arm-none-eabi", f"-mcpu={mcpu}", "-mthumb"]

    has_fpu = fpu_code in ("2", "3") or bool(re.search(r"FPU[23]", cpu_string))
    if has_fpu:
        if "DFPU" in cpu_string or mcpu == "cortex-m7":
            flags.append("-mfpu=fpv5-d16")
        elif mcpu in ("cortex-m33", "cortex-m55"):
            flags.append("-mfpu=fpv5-sp-d16")
        else:
            flags.append("-mfpu=fpv4-sp-d16")
        flags.append("-mfloat-abi=hard")
    else:
        flags.append("-mfloat-abi=soft")

    return flags


def detect_armclang_version(arm_dir: Optional[Path]) -> str:
    if arm_dir is None:
        return "6220000"
    exe = arm_dir / "ARMCLANG" / "bin" / "armclang.exe"
    if not exe.is_file():
        return "6220000"
    try:
        out = subprocess.check_output(
            [str(exe), "--version"],
            stderr=subprocess.STDOUT,
            text=True,
            timeout=5,
        )
        m = re.search(r"Arm Compiler for Embedded\s+(\d+)\.(\d+)", out)
        if m:
            return f"{int(m.group(1))}{int(m.group(2)):02d}0000"
    except Exception:
        pass
    return "6220000"


def get_lang_standards(cads: Optional[ET.Element], is_ac6: bool) -> tuple[str, str]:
    c_std = "-std=c99"
    cpp_std = "-std=c++11"
    if is_ac6:
        c_map = {
            "1": "-std=c90",
            "2": "-std=gnu90",
            "3": "-std=c99",
            "4": "-std=gnu99",
            "5": "-std=c11",
            "6": "-std=gnu11",
        }
        cpp_map = {
            "1": "-std=c++98",
            "2": "-std=gnu++98",
            "3": "-std=c++11",
            "4": "-std=gnu++11",
            "5": "-std=c++14",
            "6": "-std=gnu++14",
            "7": "-std=c++17",
            "8": "-std=gnu++17",
        }
        c_std = c_map.get(find_text(cads, "v6Lang"), "-std=c99")
        cpp_std = cpp_map.get(find_text(cads, "v6LangP"), "-std=c++11")
    else:
        c_std = "-std=c99" if find_text(cads, "uC99") == "1" else "-std=c90"
    return c_std, cpp_std


def parse_uvprojx(
    project_path: Path,
    target_name: Optional[str],
    output_path: Optional[str],
    keil_arm_dir: Optional[str],
) -> Path:
    proj_dir = project_path.parent
    tree = ET.parse(project_path)
    root = tree.getroot()

    targets = root.findall("./Targets/Target")
    if not targets:
        raise RuntimeError(f"工程中未找到 Target: {project_path}")

    target: Optional[ET.Element] = None
    if target_name:
        for t in targets:
            if find_text(t, "TargetName") == target_name:
                target = t
                break
        if target is None:
            raise RuntimeError(f"未找到指定的 Target: {target_name}")
    else:
        target = targets[0]

    selected_target_name = find_text(target, "TargetName", "default")
    is_ac6 = find_text(target, "uAC6") == "1"
    arm_dir = resolve_keil_arm_dir(keil_arm_dir)
    pack_roots = resolve_pack_roots(arm_dir)

    target_common = target.find("./TargetOption/TargetCommonOption")
    target_arm_ads = target.find("./TargetOption/TargetArmAds")
    cads = target_arm_ads.find("Cads") if target_arm_ads is not None else None
    arm_ads_misc = target_arm_ads.find("ArmAdsMisc") if target_arm_ads is not None else None

    cpu_flags = get_cpu_flags(
        find_text(arm_ads_misc, "AdsCpuType"),
        find_text(target_common, "Cpu"),
        find_text(arm_ads_misc, "uFPU"),
    )
    c_std, cpp_std = get_lang_standards(cads, is_ac6)

    compiler_macros: list[str] = []
    c_sys_includes: list[str] = []
    cpp_sys_includes: list[str] = []

    if is_ac6:
        compiler_macros.append(f"-D__ARMCC_VERSION={detect_armclang_version(arm_dir)}")
        if arm_dir:
            ac6_inc = arm_dir / "ARMCLANG" / "include"
            ac6_libcxx = ac6_inc / "libcxx"
            if ac6_libcxx.is_dir():
                cpp_sys_includes.extend(["-isystem", normalize_slash(ac6_libcxx)])
            if ac6_inc.is_dir():
                c_sys_includes.extend(["-isystem", normalize_slash(ac6_inc)])
                cpp_sys_includes.extend(["-isystem", normalize_slash(ac6_inc)])
    else:
        compiler_macros.extend(
            [
                "-D__CC_ARM",
                "-D__ARMCC_VERSION=5060960",
                "-D__packed=__attribute__((packed))",
                "-D__weak=__attribute__((weak))",
                "-D__irq=",
                "-D__inline=inline",
                "-D__forceinline=inline",
            ]
        )
        if arm_dir and (arm_dir / "ARMCC" / "include").is_dir():
            ac5_inc = ["-isystem", normalize_slash(arm_dir / "ARMCC" / "include")]
            c_sys_includes.extend(ac5_inc)
            cpp_sys_includes.extend(ac5_inc)

    vc = cads.find("VariousControls") if cads is not None else None
    project_flags = (
        split_defines(find_text(vc, "Define"))
        + split_includes(find_text(vc, "IncludePath"), proj_dir)
        + parse_misc_controls(find_text(vc, "MiscControls"), proj_dir)
        + collect_rte_flags(root, selected_target_name, proj_dir, pack_roots)
    )

    entries: list[dict[str, object]] = []
    all_paths: list[str] = [str(project_path)]

    for grp in target.findall("./Groups/Group"):
        if find_text(grp, "./GroupOption/CommonProperty/IncludeInBuild") == "0":
            continue

        grp_vc = grp.find("./GroupOption/GroupArmAds/Cads/VariousControls")
        grp_extra = (
            split_defines(find_text(grp_vc, "Define"))
            + split_includes(find_text(grp_vc, "IncludePath"), proj_dir)
            + parse_misc_controls(find_text(grp_vc, "MiscControls"), proj_dir)
        )

        for file_elem in grp.findall("./Files/File"):
            if find_text(file_elem, "./FileOption/CommonProperty/IncludeInBuild") == "0":
                continue

            file_type = find_text(file_elem, "FileType")
            file_path_raw = find_text(file_elem, "FilePath")
            if not file_path_raw:
                continue

            ext = Path(file_path_raw).suffix.lower()
            is_c = file_type == "1" or ext == ".c"
            is_cpp = file_type == "8" or ext in (".cpp", ".cc", ".cxx")
            if not is_c and not is_cpp:
                continue

            abs_file = resolve_rel_path(proj_dir, file_path_raw)
            if abs_file is None or not abs_file.is_file():
                continue
            all_paths.append(str(abs_file))

            file_vc = file_elem.find("./FileOption/FileArmAds/Cads/VariousControls")
            file_extra = (
                split_defines(find_text(file_vc, "Define"))
                + split_includes(find_text(file_vc, "IncludePath"), proj_dir)
                + parse_misc_controls(find_text(file_vc, "MiscControls"), proj_dir)
            )

            arguments = [
                "clang++" if is_cpp else "clang",
                cpp_std if is_cpp else c_std,
                *cpu_flags,
                *compiler_macros,
                *(cpp_sys_includes if is_cpp else c_sys_includes),
                *project_flags,
                *grp_extra,
                *file_extra,
                "-c",
                normalize_slash(abs_file),
            ]
            entries.append(
                {
                    "directory": normalize_slash(proj_dir),
                    "file": normalize_slash(abs_file),
                    "arguments": arguments,
                }
            )

    if output_path:
        out = Path(output_path)
        out_file = out if out.suffix.lower() == ".json" else out / "compile_commands.json"
    else:
        common_root = Path(os.path.commonpath([str(Path(p).parent) for p in all_paths]))
        out_file = common_root / "compile_commands.json"

    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(json.dumps(entries, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    compiler_label = "AC6" if is_ac6 else "AC5"
    print(
        f"[clangd] 已生成 {out_file} "
        f"（Target: {selected_target_name}, {compiler_label}, 共 {len(entries)} 个源文件）"
    )
    return out_file


def main() -> int:
    parser = argparse.ArgumentParser(
        description="解析 Keil MDK (.uvprojx) 并生成供 clangd 使用的 compile_commands.json"
    )
    parser.add_argument("-p", "--project", help=".uvprojx 路径（省略时自动在当前目录搜索）")
    parser.add_argument("-t", "--target", help="Keil Target 名称（省略时使用第一个 Target）")
    parser.add_argument("-o", "--output", help="输出目录或 json 文件路径（省略时输出到工程公共根目录）")
    parser.add_argument("--keil-arm-dir", help="Keil ARM 工具链目录（省略时自动探测）")
    args = parser.parse_args()

    if args.project:
        project_path = Path(args.project).resolve()
    else:
        matches = sorted(Path.cwd().rglob("*.uvprojx"))
        if not matches:
            print("错误: 未找到 .uvprojx 文件，请通过 --project 指定。", file=sys.stderr)
            return 1
        project_path = matches[0].resolve()

    if not project_path.is_file():
        print(f"错误: 工程文件不存在: {project_path}", file=sys.stderr)
        return 1

    parse_uvprojx(project_path, args.target, args.output, args.keil_arm_dir)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
