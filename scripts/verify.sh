#!/bin/bash
# PicView 统一验收脚本（替代原 验证/run_v*_checks.sh 的 29 个历史脚本）
#
# 用法：
#   ./scripts/verify.sh          # 默认 --l1（构建 + 核心自检 + 边界 + 精简构建校验）
#   ./scripts/verify.sh --l0     # L0 快速门禁（构建 + --smoke）
#   ./scripts/verify.sh --l1     # L1 增量验收（构建 + smoke/selftest/keytest/opentest/info + 静态检查）
#   ./scripts/verify.sh --l2     # L2 全量发布验收（L1 + 193 项 --uitest + BUILD_SELFTEST=0 + --snapshot）

set -euo pipefail
cd "$(dirname "$0")/.."

LEVEL="${1:---l1}"
STAGE_ROOT="${STAGE_ROOT:-/tmp/picview-build}"
APP="$STAGE_ROOT/PicView.app"
BIN="$APP/Contents/MacOS/PicView"
FIXTURE="验证/fixtures"
SINGLE_FILE="验证/fixtures/01 root.png"

run_l0() {
    echo "=== [L0] 构建与签名 ==="
    ./build.sh
    codesign --verify --strict "$APP"

    echo "=== [L0] --smoke ==="
    "$BIN" --smoke "$FIXTURE"
}

run_l1() {
    run_l0

    echo "=== [L1] --selftest ==="
    "$BIN" --selftest "$FIXTURE"

    echo "=== [L1] --keytest ==="
    "$BIN" --keytest "$FIXTURE"

    echo "=== [L1] --opentest（目录 + 单文件） ==="
    "$BIN" --opentest "$FIXTURE"
    "$BIN" --opentest "$SINGLE_FILE"

    echo "=== [L1] --scan / --info 校验 ==="
    SCAN_OUT="$("$BIN" --scan "$FIXTURE")"
    echo "$SCAN_OUT" | head -n 5
    echo "$SCAN_OUT" | grep -q "^count="
    "$BIN" --info "$SINGLE_FILE" | grep -q "尺寸"

    echo "=== [L1] 静态门禁：禁止 UITheme 外裸用 NSFont ==="
    BAD_FONTS="$(grep -rn "NSFont\." src/ --exclude="UITheme.swift" --exclude-dir="SelfTest" || true)"
    if [ -n "$BAD_FONTS" ]; then
        echo "FAIL  发现 UITheme 外裸用 NSFont：" >&2
        echo "$BAD_FONTS" >&2
        exit 1
    fi
    echo "PASS  无裸用 NSFont"
}

run_l2() {
    run_l1

    echo "=== [L2] --uitest（全量 193+ 项） ==="
    "$BIN" --uitest "$FIXTURE"

    echo "=== [L2] 边界路径（不存在目录应返回非 0 且不卡死） ==="
    if "$BIN" --opentest "/tmp/picview-nonexistent-$$" >/dev/null 2>&1; then
        echo "FAIL  不存在路径应返回非 0" >&2
        exit 1
    fi
    echo "PASS  不存在路径正常返回非 0"

    echo "=== [L2] 离线截图 --snapshot ==="
    SNAP_DIR="/tmp/picview-verify-snap-$$"
    "$BIN" --snapshot "$SNAP_DIR" "$FIXTURE"
    for mode in light dark; do
        for name in welcome about browse overlay settings rotated export; do
            test -s "$SNAP_DIR/$mode/$name.png"
        done
    done
    rm -rf "$SNAP_DIR"
    echo "PASS  light/dark 共 14 张离线截图生成有效"

    echo "=== [L2] 验证无自检精简构建（BUILD_SELFTEST=0） ==="
    STAGE_ROOT="/tmp/picview-release-check-$$" BUILD_SELFTEST=0 ./build.sh
    rm -rf "/tmp/picview-release-check-$$"
    echo "PASS  BUILD_SELFTEST=0 精简构建通过"
}

case "$LEVEL" in
    --l0) run_l0 ;;
    --l1) run_l1 ;;
    --l2) run_l2 ;;
    *)
        echo "用法: $0 [--l0|--l1|--l2]" >&2
        exit 2
        ;;
esac

echo
echo "VERIFY $LEVEL OK"
