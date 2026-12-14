#!/bin/bash
# 生成 PicView 独立验收用的 fixtures（只写 验证/ 目录，不碰源码/dist）
#
# 覆盖：
#   - ≥3 层嵌套（实际 4 层）
#   - 空格 / 中文 / emoji 文件名
#   - 大写扩展名（.JPG / .PNG）
#   - 隐藏文件 / 隐藏目录
#   - 非图片文件
#   - 符号链接（指向图片、指向目录）
#   - 包（.app / .bundle）内容
#   - chmod 000 的无权子目录、无权图片文件
#   - 空目录
#   - 格式：png / jpg / heic / avif / tiff / bmp / gif（动图 10 帧）
#
# 用法：./make_fixtures.sh
set -euo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
F="$BASE/fixtures"
DEEP="$BASE/fixtures_deep"
EMPTY="$BASE/fixtures_empty"
LOCKED="$BASE/fixtures_locked"
BAD="$BASE/fixtures_bad"
TMP="$BASE/.tmp-assets"
SPACES="$BASE/fixtures with spaces"

echo "==> 清理旧 fixtures"
chmod -R u+rwX "$LOCKED" "$BAD" "$F" 2>/dev/null || true
rm -rf "$F" "$DEEP" "$EMPTY" "$LOCKED" "$BAD" "$SPACES" "$TMP"
mkdir -p "$F" "$DEEP" "$EMPTY" "$LOCKED" "$BAD" "$SPACES" "$TMP"

echo "==> 用 ffmpeg 生成基础图片"
ffmpeg -y -loglevel error -f lavfi -i "testsrc=s=160x120:r=1:d=1" -frames:v 1 "$TMP/base.png"
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=s=160x120:r=1:d=1" -frames:v 1 "$TMP/base2.png"

echo "==> 用 sips 生成 jpg/heic/avif/tiff/bmp"
sips -s format jpeg "$TMP/base.png" --out "$TMP/base.jpg" >/dev/null
sips -s format heic "$TMP/base.png" --out "$TMP/base.heic" >/dev/null
sips -s format avif "$TMP/base.png" --out "$TMP/base.avif" >/dev/null
sips -s format tiff "$TMP/base.png" --out "$TMP/base.tiff" >/dev/null
sips -s format bmp  "$TMP/base.png" --out "$TMP/base.bmp"  >/dev/null

echo "==> 用 ffmpeg 生成 10 帧动图 GIF（testsrc 5fps 2s）"
ffmpeg -y -loglevel error -f lavfi -i "testsrc=s=160x120:r=5:d=2" \
  -vf "split[a][b];[a]palettegen[p];[b][p]paletteuse" "$TMP/anim.gif"

echo "==> 组装主 fixture 目录树"
cd "$F"

# --- 根目录（10 张图，含大写扩展名 / 空格 / 中文 / emoji）---
cp "$TMP/base.png"  "01 root.png"
cp "$TMP/base.jpg"  "IMG_2.JPG"                 # 大写扩展名 + 自然序测试
cp "$TMP/base.jpg"  "IMG_10.JPG"                # 自然序：应排在 IMG_2 之后
cp "$TMP/base2.png" "照片 空格 😀.PNG"            # 中文 + 空格 + emoji + 大写
cp "$TMP/base.jpg"  "中文名字.jpg"
cp "$TMP/anim.gif"  "anim.gif"                  # 动图
cp "$TMP/base.heic" "photo.heic"
cp "$TMP/base.avif" "photo.avif"
cp "$TMP/base.tiff" "photo.tiff"
cp "$TMP/base.bmp"  "photo.bmp"

# --- 非图片文件 ---
printf 'not an image\n' > notes.txt
printf '# readme\n' > README.md
printf 'no extension\n' > no_extension
printf 'fake DS_Store' > .DS_Store

# --- 隐藏文件 / 隐藏目录（应被跳过）---
cp "$TMP/base.png" ".hidden.png"
mkdir -p ".hidden_dir"
cp "$TMP/base.png" ".hidden_dir/hidden_in_dir.png"

# --- 符号链接（应被跳过）---
ln -s "01 root.png" "link to image.jpg"   # 扩展名像图片的符号链接
ln -s "L1 一层"     "link to dir"          # 指向目录的符号链接

# --- 包（.app / .bundle 内容应被跳过）---
mkdir -p "Fake.app/Contents/Resources" "Fake.bundle/Resources"
cp "$TMP/base.png" "Fake.app/Contents/Resources/inside_app.png"
cp "$TMP/base.png" "Fake.bundle/Resources/inside_bundle.png"
printf '<plist><dict><key>CFBundleIdentifier</key><string>fake</string></dict></plist>' \
  > "Fake.app/Contents/Info.plist"

# --- 空目录 ---
mkdir -p "empty_dir"

# --- 4 层嵌套（含空格 / 中文 / emoji）---
mkdir -p "L1 一层/sub_dir/L3 深层/L4 最深层🍃"
cp "$TMP/base.png" "L1 一层/L1_a.png"
cp "$TMP/base.jpg" "L1 一层/sub_dir/L2_b.jpg"
cp "$TMP/base.png" "L1 一层/sub_dir/L3 深层/L3_c.png"
cp "$TMP/base2.png" "L1 一层/sub_dir/L3 深层/L4 最深层🍃/leaf 叶子 🍃.png"

# --- chmod 000 的无权子目录（含图片，应被跳过且不崩溃）---
mkdir -p "L1 一层/无权限 000"
cp "$TMP/base.png" "L1 一层/无权限 000/locked.png"
chmod 000 "L1 一层/无权限 000"

# --- 深层 / 超长路径 fixture（40 级 + 200 字符文件名分量）---
p="$DEEP"
for i in $(seq -w 1 40); do p="$p/level-$i-dir"; done
mkdir -p "$p"
cp "$TMP/base.png" "$p/leaf-deep.png"
LONGNAME="$(printf 'L%.0s' $(seq 1 200)).png"   # 单个 204 字节文件名分量
cp "$TMP/base.png" "$DEEP/$LONGNAME"
echo "    深层 fixture 路径字节数: $(printf '%s' "$p/leaf-deep.png" | wc -c)"
echo "    超长文件名分量: ${#LONGNAME} 字符（60 位十六进制）: $(printf '%s' "$LONGNAME" | md5)"

# --- 空目录 fixture ---
mkdir -p "$EMPTY"

# --- 权限拒绝的扫描根：子项先建好，再把根 chmod 000 ---
cp "$TMP/base.png" "$LOCKED/locked-root-child.png"
chmod 000 "$LOCKED"

# --- 不可解码 / 不可读文件 fixture（错误路径，selftest 只跑主 fixture）---
printf 'this is definitely not a jpeg payload' > "$BAD/bad.jpg"
cp "$TMP/base.png" "$BAD/unreadable.png"
chmod 000 "$BAD/unreadable.png"
cp "$TMP/base.png" "$BAD/good.png"

echo "==> 含空格的路径 fixture（中文 + 空格 + emoji 目录名与文件名）"
mkdir -p "$SPACES/子 目录 🍃"
cp "$TMP/base.png" "$SPACES/子 目录 🍃/图 片 😀.png"

echo "==> 清理临时素材"
rm -rf "$TMP"

echo
echo "==> fixture 完成，文件类型抽查："
file -b "$F/01 root.png" "$F/IMG_2.JPG" "$F/anim.gif" "$F/photo.heic" "$F/photo.avif" "$F/photo.tiff" "$F/photo.bmp" | sed 's/^/    /'
echo
echo "==> 主 fixture 树（find，仅展示 4 层；chmod 000 目录会报 Permission denied，属预期）："
(find "$F" -maxdepth 4 2>/dev/null || true) | sort | sed 's/^/    /'
echo
echo "==> 各 fixture 根："
for d in "$F" "$DEEP" "$EMPTY" "$LOCKED" "$BAD" "$SPACES"; do
  printf '    %s\n' "$d"
done
echo "主 fixture 可识别图片（按扩展名，含被跳过项前的理论值）: 14 张"
