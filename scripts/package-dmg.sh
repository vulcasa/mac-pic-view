#!/bin/bash
# 一键打包 PicView 发布的 DMG 镜像（纯系统自带 hdiutil，零第三方依赖）
#
# 用法：
#   ./scripts/package-dmg.sh                       # 默认打 Universal（arm64+x86_64）、无自检精简版、ad-hoc 自签 DMG
#   UNIVERSAL=0 ./scripts/package-dmg.sh           # 仅打本机单架构 DMG（更快）
#   BUILD_SELFTEST=1 ./scripts/package-dmg.sh      # 保留内置自检命令
#
# 带 Apple Developer ID 签名与公证（需提前配置 notarytool profile）：
#   xcrun notarytool store-credentials "picview-notary" --apple-id "<你的AppleID>" --team-id "<TeamID>" --password "<App专用密码>"
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE="picview-notary" \
#   ./scripts/package-dmg.sh

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PicView"
UNIVERSAL="${UNIVERSAL:-1}"
BUILD_SELFTEST="${BUILD_SELFTEST:-0}"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)"
ARCH_LABEL="$( [ "$UNIVERSAL" = "1" ] && echo "universal" || uname -m )"

OUT_DIR="${OUT_DIR:-dist}"
OUT_DMG="$OUT_DIR/${APP_NAME}-${VERSION}-${ARCH_LABEL}.dmg"

WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/picview-dmg.XXXXXX")"
STAGE_ROOT="$WORK_ROOT/build-stage"
DMG_STAGE="$WORK_ROOT/dmg-root"
trap 'rm -rf "$WORK_ROOT"' EXIT

echo "==> 构建 ${APP_NAME} ${VERSION}（${ARCH_LABEL}，自检=${BUILD_SELFTEST}）"
STAGE_ROOT="$STAGE_ROOT" \
UNIVERSAL="$UNIVERSAL" \
BUILD_SELFTEST="$BUILD_SELFTEST" \
SIGN_IDENTITY="${SIGN_IDENTITY:-}" \
./build.sh

APP_PATH="$STAGE_ROOT/${APP_NAME}.app"
if [ ! -d "$APP_PATH" ]; then
    echo "错误：未找到构建产物 $APP_PATH" >&2
    exit 1
fi

echo "==> 准备 DMG 内容（含 Applications 拖拽快捷方式）"
mkdir -p "$DMG_STAGE" "$OUT_DIR"
ditto "$APP_PATH" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"
xattr -cr "$DMG_STAGE/${APP_NAME}.app" 2>/dev/null || true

echo "==> 生成压缩 DMG：$OUT_DMG"
rm -f "$OUT_DMG"
hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$OUT_DMG" >/dev/null

if [ -n "${SIGN_IDENTITY:-}" ]; then
    echo "==> 对 DMG 签名"
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$OUT_DMG"
    codesign --verify --verbose=1 "$OUT_DMG"
fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
    if [ -z "${SIGN_IDENTITY:-}" ]; then
        echo "错误：公证前必须同时指定 SIGN_IDENTITY（Developer ID Application 证书）" >&2
        exit 1
    fi
    echo "==> 提交 Apple 公证（profile: $NOTARY_PROFILE）"
    xcrun notarytool submit "$OUT_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    echo "==> 装订公证票据（staple）"
    xcrun stapler staple "$OUT_DMG"
    xcrun stapler validate "$OUT_DMG"
fi

echo
echo "=== 打包完成 ==="
echo "文件：$OUT_DMG"
echo "大小：$(du -h "$OUT_DMG" | awk '{print $1}')"
echo "架构：$(lipo -archs "$APP_PATH/Contents/MacOS/$APP_NAME")"
echo "SHA256：$(shasum -a 256 "$OUT_DMG" | awk '{print $1}')"
if [ -z "${NOTARY_PROFILE:-}" ]; then
    echo
    echo "提示：当前为未公证自签版本；他人从网络下载安装后首次运行可执行："
    echo "  xattr -dr com.apple.quarantine /Applications/${APP_NAME}.app"
fi
