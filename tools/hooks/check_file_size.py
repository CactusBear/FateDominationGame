#!/usr/bin/env python3
"""提交前文件大小检查：拒绝新增或变大的超标文件，已超标但没变大的放行。

用法：
  pre-commit 钩子调用：python tools/hooks/check_file_size.py
  手动检查指定文件：  python tools/hooks/check_file_size.py --files a.gd b.gd
  列出当前所有超标文件：python tools/hooks/check_file_size.py --list-all

阈值与跳过规则全部来自 tools/hooks/file_size_config.json，不写死在脚本里。
"""
import argparse
import fnmatch
import json
import os
import subprocess
import sys

ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or os.getcwd()
CONFIG_PATH = os.path.join(ROOT, "tools", "hooks", "file_size_config.json")


def load_config():
    with open(CONFIG_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def git_lines(*args):
    out = subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
    return [x for x in out.stdout.splitlines() if x]


def is_skipped(path, cfg):
    p = path.replace("\\", "/")
    if p in cfg.get("skip_exact_paths", []):
        return True
    if any(p.startswith(d) for d in cfg["skip_dir_prefixes"]):
        return True
    name = os.path.basename(p)
    return any(fnmatch.fnmatch(name, pat) for pat in cfg["skip_name_patterns"])


def head_size(path):
    """HEAD 中该文件的字节数；新文件返回 None。"""
    r = subprocess.run(["git", "-C", ROOT, "cat-file", "-s", "HEAD:" + path], capture_output=True, text=True)
    return int(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip().isdigit() else None


def staged_size(path):
    r = subprocess.run(["git", "-C", ROOT, "cat-file", "-s", ":" + path], capture_output=True, text=True)
    return int(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip().isdigit() else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--files", nargs="*")
    ap.add_argument("--list-all", action="store_true")
    args = ap.parse_args()
    cfg = load_config()
    limit_bytes = cfg["max_tokens"] * cfg["bytes_per_token"]

    if args.list_all:
        for f in git_lines("ls-files"):
            if is_skipped(f, cfg):
                continue
            fp = os.path.join(ROOT, f)
            if os.path.isfile(fp) and os.path.getsize(fp) > limit_bytes:
                print(f"{os.path.getsize(fp) // 1024}KB\t{f}")
        return 0

    if args.files is not None:
        targets = [(f.replace("\\", "/"), os.path.getsize(os.path.join(ROOT, f))) for f in args.files if os.path.isfile(os.path.join(ROOT, f))]
        compare_head = False
    else:
        targets = []
        for f in git_lines("diff", "--cached", "--name-only", "--diff-filter=AM"):
            s = staged_size(f)
            if s is not None:
                targets.append((f, s))
        compare_head = True

    bad = []
    for f, size in targets:
        if is_skipped(f, cfg) or size <= limit_bytes:
            continue
        old = head_size(f) if compare_head else None
        if old is not None and size <= old:
            continue  # 历史遗留的超标文件，没变大就放行
        bad.append((f, size, old))

    if not bad:
        return 0
    print(f"\n[文件大小检查] 以下文件超过 {cfg['max_tokens']} token（约 {limit_bytes // 1024} KB），提交被拒绝：", file=sys.stderr)
    for f, size, old in bad:
        tail = "新文件" if old is None else f"原 {old // 1024} KB，变大了"
        print(f"  {f}: {size // 1024} KB（{tail}）", file=sys.stderr)
    print("请按功能把它拆成几个文件后再提交。", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
