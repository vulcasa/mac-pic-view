#!/bin/bash
# 生成 resources/AppIcon.icns（1024 主图 → 全套尺寸 → iconutil）
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="resources"
WORK="build/icon-work"
ICONSET="$WORK/AppIcon.iconset"

rm -rf "$WORK"
mkdir -p "$OUT" "$ICONSET"

echo "==> 绘制 1024x1024 主图"
swiftc -O -module-cache-path "$WORK/module-cache" -o "$WORK/makeicon" tools/make-icon.swift
"$WORK/makeicon" "$WORK/icon-1024.png"

echo "==> 生成各尺寸"
cp "$WORK/icon-1024.png" "$ICONSET/icon_512x512@2x.png"
for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
            "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" "512 icon_256x256@2x" \
            "512 icon_512x512"; do
    set -- $spec
    sips -z "$1" "$1" "$WORK/icon-1024.png" --out "$ICONSET/$2.png" >/dev/null
done

echo "==> 打包 icns"
iconutil -c icns "$ICONSET" -o "$OUT/AppIcon.icns"
echo "完成：$OUT/AppIcon.icns"
