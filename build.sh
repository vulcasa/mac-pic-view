#!/bin/bash
# 构建 PicView.app（纯命令行，不需要 Xcode 工程）
#
# 用法：
#   ./build.sh                        # 构建（本地 ad-hoc 自签名，等价 Xcode 的 "Sign to Run Locally"）
#   SIGN_IDENTITY="My Cert Name" ./build.sh   # 用你自己的证书签名
#   ./install.sh                      # 构建后再安装到 /Applications
#
# 说明：
# - 工作区在 iCloud 同步目录，直接在项目里签名会被同步进程补 FinderInfo 导致 codesign 失败/签名不完整，
#   因此只在 /tmp/picview-build 里组装+签名，不在项目里留下 .app 副本；
# - 安装用 ./install.sh（会把 /tmp/picview-build/PicView.app 复制到 /Applications 并刷新 LaunchServices）。

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PicView"
BUILD="build"
STAGE_ROOT="/tmp/picview-build"
STAGE="$STAGE_ROOT/$APP_NAME.app"

rm -rf "$BUILD" "$STAGE_ROOT"
mkdir -p "$BUILD" "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"

if [ ! -f resources/AppIcon.icns ]; then
    echo "==> 生成图标"
    tools/make-icon.sh
fi

echo "==> 编译 $APP_NAME"
swiftc -O -wmo \
    -target "$(uname -m)-apple-macos13.0" \
    -module-cache-path "$BUILD/module-cache" \
    -o "$BUILD/$APP_NAME" \
    src/PicView.swift

echo "==> 组装 App Bundle（临时目录，避开 iCloud 同步）"
cp "$BUILD/$APP_NAME" "$STAGE/Contents/MacOS/$APP_NAME"
cp Info.plist "$STAGE/Contents/Info.plist"
# 注入构建时间与 git 短哈希（只写进 bundle 的 Info.plist，不写进源码/用户数据）
BUILD_TIME="$(date '+%Y-%m-%d %H:%M:%S %z')"
GIT_COMMIT="$(git -C "$(dirname "$0")" rev-parse --short HEAD 2>/dev/null || true)"
[ -n "$GIT_COMMIT" ] || GIT_COMMIT="unknown"
plutil -replace PicViewBuildTime -string "$BUILD_TIME" "$STAGE/Contents/Info.plist"
plutil -replace PicViewGitCommit -string "$GIT_COMMIT" "$STAGE/Contents/Info.plist"
cp resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"
xattr -cr "$STAGE" 2>/dev/null || true

echo "==> 签名"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$SIGN_IDENTITY" "$STAGE"
    echo "    使用证书：$SIGN_IDENTITY"
else
    codesign --force --sign - "$STAGE"
    echo "    本地自签名（ad-hoc）"
fi
codesign --verify --strict "$STAGE"
echo "签名有效"

echo
echo "完成：$STAGE"
echo "安装：./install.sh"
