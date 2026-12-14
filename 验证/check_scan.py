#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""解析 run_cli_checks.sh 的日志并做断言：
- 主 fixture：数量/包含项/跳过项/自然序/父目录优先/DFS/路径真实存在
- 边界 fixture：各 --scan 的 count 与 exit code
"""
import os
import re
import sys

BASE = os.path.dirname(os.path.abspath(__file__))
LOGS = os.path.join(BASE, "logs")
FIX = os.path.join(BASE, "fixtures")

failures = []


def check(cond, label):
    print(("PASS  " if cond else "FAIL  ") + label)
    if not cond:
        failures.append(label)


def read_log(name):
    p = os.path.join(LOGS, name)
    with open(p, encoding="utf-8", errors="replace") as f:
        return f.read()


def scan_items(text):
    count = None
    items = []
    exit_code = None
    for line in text.splitlines():
        m = re.match(r"^count=(\d+)$", line)
        if m:
            count = int(m.group(1))
            continue
        m = re.match(r"^(\d+)\t(.+)$", line)
        if m:
            items.append(m.group(2))
        m = re.match(r"^(?:scan_)?exit=(\d+)$", line)
        if m:
            exit_code = int(m.group(1))
    return count, items, exit_code


def rel(p):
    return os.path.relpath(p, FIX)


# ---------------- 主 fixture ----------------
main = read_log("scan.log")
count, items, exit_code = scan_items(main)
m = re.search(r"^main_locked_mode=(\S+)$", main, re.M)
main_mode = m.group(1) if m else "(缺失)"
check(main_mode == "d---------", f"扫描时无权限子目录 mode 为 000（实际 {main_mode}）")
check(count == 14, f"主 fixture --scan count=14（实际 {count}）")
check(exit_code == 0, f"主 fixture --scan exit=0（实际 {exit_code}）")

expected = {
    "01 root.png",
    "IMG_2.JPG",
    "IMG_10.JPG",
    "照片 空格 😀.PNG",
    "中文名字.jpg",
    "anim.gif",
    "photo.heic",
    "photo.avif",
    "photo.tiff",
    "photo.bmp",
    "L1 一层/L1_a.png",
    "L1 一层/sub_dir/L2_b.jpg",
    "L1 一层/sub_dir/L3 深层/L3_c.png",
    "L1 一层/sub_dir/L3 深层/L4 最深层🍃/leaf 叶子 🍃.png",
}
actual = {rel(p) for p in items}
check(actual == expected, f"包含项完全匹配（多出={sorted(actual - expected)}，缺失={sorted(expected - actual)}）")

check(all(os.path.isfile(p) for p in items), "14 条路径在磁盘上均为普通文件")

blob = "\n".join(items)
for skipped, label in [
    (".hidden.png", "隐藏文件 .hidden.png 被跳过"),
    (".hidden_dir", "隐藏目录 .hidden_dir 被跳过"),
    ("link to image.jpg", "图片符号链接被跳过"),
    ("link to dir", "目录符号链接被跳过"),
    ("Fake.app", ".app 包内容被跳过"),
    ("Fake.bundle", ".bundle 包内容被跳过"),
    ("无权限 000", "chmod 000 无权子目录被跳过"),
    ("notes.txt", "非图片文件 notes.txt 未被收录"),
    ("empty_dir", "空目录未产生条目"),
]:
    check(skipped not in blob, label)

# 自然序：IMG_2 在 IMG_10 之前
names = [rel(p) for p in items]
i2, i10 = names.index("IMG_2.JPG"), names.index("IMG_10.JPG")
check(i2 < i10, f"自然序 IMG_2 在 IMG_10 之前（索引 {i2} < {i10}）")

# 父目录图片先于子目录：所有根级图片索引 < 所有嵌套图片索引
root_idx = [i for i, n in enumerate(names) if "/" not in n]
nested_idx = [i for i, n in enumerate(names) if "/" in n]
check(max(root_idx) < min(nested_idx), f"父目录图片先于子目录（根级最大索引 {max(root_idx)} < 嵌套最小索引 {min(nested_idx)}）")

# DFS：每个目录首次出现前，其父目录必须已出现过（与 selftest 同口径）
seen = set()
parent_first = True
for n in names:
    d = os.path.dirname(n)
    if d in seen:
        continue
    parent = os.path.dirname(d)
    if seen and parent not in seen:
        parent_first = False
    seen.add(d)
check(parent_first, "DFS 顺序：父目录先于子目录（逐级）")

# 大写扩展名 / 中文 / emoji 文件名确实进入结果
check(any(n.endswith(".JPG") for n in names), "大写扩展名 .JPG 被收录")
check(any(n.endswith(".PNG") for n in names), "大写扩展名 .PNG 被收录")
check("照片 空格 😀.PNG" in names, "含空格+中文+emoji 的文件名被收录")
check(any("leaf 叶子 🍃.png" in n for n in names), "4 层嵌套的 emoji 文件名被收录")

# ---------------- 边界 fixture ----------------
cases = {
    "scan_singlefile.log": (0, 0, "扫描根为单文件 IMG_2.JPG"),
    "scan_empty.log": (0, 0, "扫描根为空目录"),

    "scan_deep.log": (2, 0, "深层(40 级)+204 字符文件名 fixture"),
    "scan_spaces.log": (1, 0, "路径含空格/中文/emoji 的目录"),
    "scan_bad.log": (3, 0, "含不可解码/不可读文件的目录（按扩展名收录）"),
    "scan_nonexistent.log": (0, 0, "不存在的路径"),
}
for log_name, (want_count, want_exit, label) in cases.items():
    text = read_log(log_name)
    c, its, ec = scan_items(text)
    check(c == want_count and ec == want_exit, f"{label}: count={c} exit={ec}（期望 {want_count}/{want_exit}）")

# chmod 000 扫描根：必须记录到当时的 000 mode，且 count=0、exit=0
sl = read_log("scan_locked.log")
c, its, ec = scan_items(sl)
m = re.search(r"^locked_mode=(\S+)$", sl, re.M)
locked_mode = m.group(1) if m else "(缺失)"
check(locked_mode == "d---------" and c == 0 and ec == 0,
      f"扫描根为 chmod 000 目录（读取时 mode={locked_mode}）: count={c} exit={ec}（期望 0/0）")

# 深层 fixture 的路径长度（证据）
deep = read_log("scan_deep.log")
deep_paths = [line.split("\t", 1)[1] for line in deep.splitlines() if re.match(r"^\d+\t", line)]
if deep_paths:
    max_len = max(len(p.encode("utf-8")) for p in deep_paths)
    check(max_len > 600, f"深层 fixture 路径字节长度 {max_len}B（>600B，验证未被截断）")

# ---------------- selftest / keytest 结论 ----------------
def mode_log(log_name, ok_marker, bad_marker, label):
    text = read_log(log_name)
    c, _, ec = scan_items(text)
    passes = text.count("PASS  ")
    fails = text.count("FAIL  ")
    check(ok_marker in text and fails == 0 and ec == 0,
          f"{label}: {ok_marker} / PASS {passes} 项 / FAIL {fails} 项 / exit={ec}")
    return passes

p_self = mode_log("selftest.log", "SELFTEST OK", "SELFTEST FAILED", "主 fixture --selftest")
p_key = mode_log("keytest.log", "KEYTEST OK", "KEYTEST FAILED", "主 fixture --keytest")
mode_log("keytest_bad.log", "KEYTEST OK", "KEYTEST FAILED", "坏文件目录 --keytest（错误路径不崩溃）")

print()
print("ALL CHECKS PASSED" if not failures else f"CHECK FAILURES: {len(failures)}")
sys.exit(0 if not failures else 1)
