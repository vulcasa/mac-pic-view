#!/bin/bash
# 构建 PicView.app（纯命令行，不需要 Xcode 工程）
#
# 用法：
#   ./build.sh                                # 构建本机架构（含内置自检，ad-hoc 自签名）
#   UNIVERSAL=1 ./build.sh                    # 构建 Universal Binary（arm64 + x86_64）
#   BUILD_SELFTEST=0 ./build.sh               # 构建不含自检代码的精简发布二进制
#   SIGN_IDENTITY="My Cert Name" ./build.sh   # 用指定证书签名
#   ./install.sh                              # 安装到 /Applications
#
# 说明：
# - 工作区可能在 iCloud 同步目录，直接在项目里签名会被同步进程补 FinderInfo 导致 codesign 失败，
#   因此只在 $STAGE_ROOT（默认 /tmp/picview-build）里组装+签名，不在项目里留下 .app 副本。

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PicView"
BUILD="build"
STAGE_ROOT="${STAGE_ROOT:-/tmp/picview-build}"
STAGE="$STAGE_ROOT/$APP_NAME.app"
BUILD_SELFTEST="${BUILD_SELFTEST:-1}"
STRICT_WARNINGS="${STRICT_WARNINGS:-1}"
UNIVERSAL="${UNIVERSAL:-0}"

rm -rf "$BUILD" "$STAGE_ROOT"
mkdir -p "$BUILD" "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"

if [ ! -f resources/AppIcon.icns ]; then
    echo "==> 生成图标"
    tools/make-icon.sh
fi

SWIFT_SOURCES=()
while IFS= read -r file; do
    if [ "$BUILD_SELFTEST" = "0" ] && [[ "$file" == src/SelfTest/* ]]; then
        continue
    fi
    SWIFT_SOURCES+=("$file")
done < <(find src -name '*.swift' | sort)

if [ "${#SWIFT_SOURCES[@]}" -eq 0 ]; then
    echo "错误：src/ 下没有找到 Swift 源文件" >&2
    exit 1
fi

EXTRA_FLAGS=()
if [ "$BUILD_SELFTEST" = "1" ]; then
    EXTRA_FLAGS+=(-DINCLUDE_SELFTEST)
fi
if [ "$STRICT_WARNINGS" = "1" ]; then
    EXTRA_FLAGS+=(-warnings-as-errors)
fi

compile_arch() {
    local arch="$1"
    local out="$2"
    swiftc -O -wmo \
        -target "${arch}-apple-macos13.0" \
        -module-cache-path "$BUILD/module-cache" \
        "${EXTRA_FLAGS[@]}" \
        -o "$out" \
        "${SWIFT_SOURCES[@]}"
}

echo "==> 编译 ${APP_NAME}（${#SWIFT_SOURCES[@]} 个文件，自检=${BUILD_SELFTEST}，Universal=${UNIVERSAL}）"
if [ "$UNIVERSAL" = "1" ]; then
    compile_arch arm64 "$BUILD/${APP_NAME}-arm64"
    compile_arch x86_64 "$BUILD/${APP_NAME}-x86_64"
    lipo -create "$BUILD/${APP_NAME}-arm64" "$BUILD/${APP_NAME}-x86_64" -output "$BUILD/$APP_NAME"
else
    compile_arch "$(uname -m)" "$BUILD/$APP_NAME"
fi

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
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGE"
    echo "    使用证书（Hardened Runtime）：$SIGN_IDENTITY"
else
    codesign --force --sign - "$STAGE"
    echo "    本地自签名（ad-hoc）"
fi
codesign --verify --strict "$STAGE"
echo "签名有效"

echo
echo "完成：$STAGE"
echo "安装：./install.sh"
