#!/usr/bin/env python3
"""
通用项目本地备份脚本：解析 .gitignore 规则并打包为紧凑的 .zip 压缩包。

仅依赖 Python 标准库，无需项目已初始化 Git，可直接复制到任意项目中使用。

用法：
    python backup_project.py                       # 备份当前目录到上一级目录
    python backup_project.py -o D:/Backups         # 指定输出目录
    python backup_project.py --dry-run             # 仅预览将打包的文件统计与最大文件
    python backup_project.py --include-git         # 备份时一并包含 .git 目录
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import re
import sys
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Optional


@dataclass(frozen=True)
class IgnoreRule:
    base_rel: str  # .gitignore 所在目录相对项目根的路径（"" 表示根目录）
    regex: re.Pattern[str]
    negated: bool
    dir_only: bool
    anchored: bool


def _glob_to_regex(pattern: str) -> str:
    """将 gitignore glob 模式转换为正则表达式（不含首尾锚点）。"""
    out: list[str] = []
    i = 0
    n = len(pattern)
    while i < n:
        ch = pattern[i]
        if ch == "*":
            if i + 1 < n and pattern[i + 1] == "*":
                # 处理 **
                if i + 2 < n and pattern[i + 2] == "/":
                    out.append("(?:.*/)?")
                    i += 3
                else:
                    out.append(".*")
                    i += 2
            else:
                out.append("[^/]*")
                i += 1
        elif ch == "?":
            out.append("[^/]")
            i += 1
        elif ch == "[":
            j = i + 1
            if j < n and pattern[j] in ("!", "^"):
                j += 1
            if j < n and pattern[j] == "]":
                j += 1
            while j < n and pattern[j] != "]":
                j += 1
            if j >= n:
                out.append(r"\[")
                i += 1
            else:
                inner = pattern[i + 1 : j]
                if inner.startswith("!"):
                    inner = "^" + inner[1:]
                out.append("[" + inner + "]")
                i = j + 1
        else:
            out.append(re.escape(ch))
            i += 1
    return "".join(out)


def parse_gitignore_file(gitignore_path: Path, project_root: Path) -> list[IgnoreRule]:
    """解析单个 .gitignore 文件为规则列表。"""
    rules: list[IgnoreRule] = []
    if not gitignore_path.is_file():
        return rules

    rel_dir = gitignore_path.parent.relative_to(project_root).as_posix()
    base_rel = "" if rel_dir == "." else rel_dir

    for raw_line in gitignore_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw_line.rstrip("\r\n")
        # 去除未转义的尾部空格
        if not line.endswith("\\ "):
            line = line.rstrip(" \t")
        if not line or line.startswith("#"):
            continue

        negated = False
        if line.startswith("!"):
            negated = True
            line = line[1:]
        elif line.startswith(r"\#") or line.startswith(r"\!"):
            line = line[1:]

        if not line:
            continue

        dir_only = line.endswith("/")
        if dir_only:
            line = line[:-1]

        if not line:
            continue

        # 按 gitignore 规范：含 '/'（除尾部斜杠外）即视为相对 .gitignore 所在目录锚定
        anchored = "/" in line
        if line.startswith("/"):
            line = line[1:]

        body = _glob_to_regex(line)
        if anchored:
            regex = re.compile(f"^{body}$")
        else:
            regex = re.compile(f"^(?:.*/)?{body}$")

        rules.append(
            IgnoreRule(
                base_rel=base_rel,
                regex=regex,
                negated=negated,
                dir_only=dir_only,
                anchored=anchored,
            )
        )

    return rules


def is_ignored(rel_posix: str, is_dir: bool, rules: list[IgnoreRule]) -> bool:
    """按 gitignore 顺序求值（后匹配规则覆盖先匹配规则）。"""
    ignored = False
    for rule in rules:
        if rule.dir_only and not is_dir:
            continue

        if rule.base_rel:
            prefix = rule.base_rel + "/"
            if not rel_posix.startswith(prefix):
                continue
            target = rel_posix[len(prefix) :]
        else:
            target = rel_posix

        if rule.regex.match(target):
            ignored = not rule.negated
    return ignored


def format_size(num_bytes: int) -> str:
    size = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB"):
        if size < 1024.0 or unit == "GB":
            return f"{size:.2f} {unit}" if unit != "B" else f"{int(size)} B"
        size /= 1024.0
    return f"{num_bytes} B"


def collect_files(
    project_root: Path,
    include_git: bool,
    exclude_abs_paths: set[Path],
) -> tuple[list[Path], int, int]:
    """遍历项目目录，按 .gitignore 过滤，返回 (待打包文件列表, 跳过目录数, 跳过文件数)。"""
    rules_by_dir: dict[Path, list[IgnoreRule]] = {}
    root_gitignore = project_root / ".gitignore"
    root_rules = parse_gitignore_file(root_gitignore, project_root)
    rules_by_dir[project_root] = root_rules

    included_files: list[Path] = []
    skipped_dirs = 0
    skipped_files = 0

    for current_str, dirnames, filenames in os.walk(project_root, topdown=True):
        current_dir = Path(current_str)

        # 合并父目录规则 + 当前目录 .gitignore（若存在）
        if current_dir == project_root:
            active_rules = list(root_rules)
        else:
            parent_rules = rules_by_dir.get(current_dir.parent, root_rules)
            local_gitignore = current_dir / ".gitignore"
            if local_gitignore.is_file():
                active_rules = parent_rules + parse_gitignore_file(local_gitignore, project_root)
            else:
                active_rules = parent_rules
            rules_by_dir[current_dir] = active_rules

        # 过滤子目录（原地修改 dirnames 以剪枝，避免扫描 node_modules/.venv 等大目录）
        kept_dirs: list[str] = []
        for dname in sorted(dirnames):
            if dname == ".git" and not include_git:
                skipped_dirs += 1
                continue
            dpath = current_dir / dname
            if dpath.resolve() in exclude_abs_paths:
                skipped_dirs += 1
                continue
            rel = dpath.relative_to(project_root).as_posix()
            if is_ignored(rel, is_dir=True, rules=active_rules):
                skipped_dirs += 1
                continue
            kept_dirs.append(dname)
        dirnames[:] = kept_dirs

        # 过滤文件
        for fname in sorted(filenames):
            fpath = current_dir / fname
            if fpath.resolve() in exclude_abs_paths:
                skipped_files += 1
                continue
            rel = fpath.relative_to(project_root).as_posix()
            if is_ignored(rel, is_dir=False, rules=active_rules):
                skipped_files += 1
                continue
            included_files.append(fpath)

    return included_files, skipped_dirs, skipped_files


def main() -> int:
    parser = argparse.ArgumentParser(
        description="按 .gitignore 规则打包项目为轻量级本地备份 .zip"
    )
    parser.add_argument(
        "-r",
        "--root",
        help="项目根目录（省略时默认当前工作目录）",
    )
    parser.add_argument(
        "-o",
        "--output",
        help="输出目录或 .zip 完整路径（省略时默认输出到项目上一级目录）",
    )
    parser.add_argument(
        "--include-git",
        action="store_true",
        help="备份时包含 .git 目录（默认不包含以减小体积）",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="仅预览将打包的文件数量、体积和最大的 10 个文件，不生成压缩包",
    )
    args = parser.parse_args()

    project_root = Path(args.root).resolve() if args.root else Path.cwd().resolve()
    if not project_root.is_dir():
        print(f"错误: 目录不存在: {project_root}", file=sys.stderr)
        return 1

    timestamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    default_name = f"{project_root.name}_{timestamp}.zip"

    if args.output:
        out_path = Path(args.output).resolve()
        zip_path = out_path if out_path.suffix.lower() == ".zip" else out_path / default_name
    else:
        zip_path = project_root.parent / default_name

    exclude_paths = {zip_path.resolve()}
    files, skipped_dirs, skipped_files = collect_files(
        project_root=project_root,
        include_git=args.include_git,
        exclude_abs_paths=exclude_paths,
    )

    total_raw = sum(f.stat().st_size for f in files)

    if args.dry_run:
        print(f"[预览] 项目目录: {project_root}")
        print(f"[预览] 将打包 {len(files)} 个文件（原始大小 {format_size(total_raw)}），跳过 {skipped_dirs} 个目录 / {skipped_files} 个文件")
        top_files = sorted(files, key=lambda p: p.stat().st_size, reverse=True)[:10]
        if top_files:
            print("[预览] 体积最大的文件 Top 10:")
            for f in top_files:
                rel = f.relative_to(project_root).as_posix()
                print(f"  {format_size(f.stat().st_size):>10}  {rel}")
        return 0

    zip_path.parent.mkdir(parents=True, exist_ok=True)
    root_prefix = project_root.name

    with zipfile.ZipFile(
        zip_path,
        mode="w",
        compression=zipfile.ZIP_DEFLATED,
        compresslevel=9,
    ) as zf:
        for f in files:
            arcname = f"{root_prefix}/{f.relative_to(project_root).as_posix()}"
            zf.write(f, arcname=arcname)

    zip_size = zip_path.stat().st_size
    ratio = (zip_size / total_raw * 100.0) if total_raw > 0 else 0.0
    print(f"[备份完成] {zip_path}")
    print(
        f"  文件数: {len(files)}（跳过 {skipped_dirs} 目录 / {skipped_files} 文件）\n"
        f"  压缩前: {format_size(total_raw)} -> 压缩后: {format_size(zip_size)} ({ratio:.1f}%)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
