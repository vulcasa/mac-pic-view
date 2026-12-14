#!/bin/bash
# 把 /tmp/picview-build/PicView.app（由 ./build.sh 生成）安装到 /Applications（或 $INSTALL_DIR），
# 清理扩展属性、必要时重签，并刷新 LaunchServices 关联（图片/文件夹「打开方式」）。
#
# 用法：
#   ./build.sh && ./install.sh                 # 构建后安装到 /Applications
#   INSTALL_DIR=~/Applications ./install.sh    # 想装到用户目录时

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PicView"
STAGE_ROOT="${STAGE_ROOT:-/tmp/picview-build}"
SOURCE="$STAGE_ROOT/$APP_NAME.app"
TARGET_DIR="${INSTALL_DIR:-/Applications}"
TARGET="$TARGET_DIR/$APP_NAME.app"

if [ ! -d "$SOURCE" ]; then
    echo "找不到 $SOURCE，请先运行 ./build.sh" >&2
    exit 1
fi

if [ -d "$TARGET_DIR" ] && [ ! -w "$TARGET_DIR" ]; then
    echo "没有写入 $TARGET_DIR 的权限；可改用用户目录安装：INSTALL_DIR=~/Applications ./install.sh" >&2
    exit 1
fi

echo "==> 安装到 $TARGET"
mkdir -p "$TARGET_DIR"
# 先卸载旧副本的 LaunchServices 登记，避免「打开方式」里出现重复项
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -u "$TARGET" >/dev/null 2>&1 || true
fi
rm -rf "$TARGET"
ditto "$SOURCE" "$TARGET"
xattr -cr "$TARGET" 2>/dev/null || true
# 构建阶段已签名；清扩展属性不影响签名，校验不过时再重签
if ! codesign --verify --strict "$TARGET" 2>/dev/null; then
    codesign --force --sign - "$TARGET"
fi
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -f "$TARGET" >/dev/null 2>&1 || true
fi

echo "==> 校验"
codesign --verify --strict "$TARGET"

# 安装成功后删掉 /tmp 里的临时构建副本（并撤销它的 LaunchServices 登记），
# 保证系统里只有 /Applications 这一个「看图」，不会在「打开方式」里出现重复项。
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -u "$SOURCE" >/dev/null 2>&1 || true
fi
rm -rf "$SOURCE"
rmdir "$(dirname "$SOURCE")" 2>/dev/null || true

echo
echo "完成：$TARGET"
echo "打开：从「启动台 / 访达 → 应用程序」双击 PicView"
echo "卸载：rm -rf \"$TARGET\""
