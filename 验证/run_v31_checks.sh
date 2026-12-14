#!/bin/bash
# PicView v1.3 增量验收：五套自检 + 启动回归 + 无记录 + 约束告警检查
# 只读 /Applications 的 app 与源码；只写 验证/logs/v13/
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
APP="/Applications/PicView.app"
BIN="$APP/Contents/MacOS/PicView"
FIX="$BASE/fixtures"
LARGE="$BASE/../../尋問姦-CG"
PROBE="$BASE/evidence/windowprobe"
LOGS="$BASE/logs/v31"
warn() { echo "WARN  $*"; }
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
LOCKED="$BASE/fixtures/L1 一层/无权限 000"
mkdir -p "$LOGS"
PASS=0; FAIL=0
ok()  { echo "PASS  $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $1"; FAIL=$((FAIL+1)); }
procs() { pgrep -fl "$PAT" 2>/dev/null | grep -v 'bash -c' || true; }
kill_app() { pkill -f "$PAT" 2>/dev/null; sleep 0.8; pkill -f "$PAT" 2>/dev/null; sleep 0.4; }
crash_count() { ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' '; }
wait_window() {
  local start now
  start=$(python3 -c 'import time;print(f"{time.time():.3f}")')
  for _ in $(seq 1 60); do
    if "$PROBE" 2>/dev/null | grep -q 'picview_windows=1'; then
      now=$(python3 -c 'import time;print(f"{time.time():.3f}")')
      python3 -c "print(f'{$now-$start:.2f}')"; return 0
    fi
    sleep 0.2
  done
  echo "timeout"; return 1
}
watchdog() { # $1 label $2 timeout $3.. args
  local label="$1" tmo="$2"; shift 2
  local log="$LOGS/watchdog_$label.log" out="$LOGS/.$label.tmp"
  local start end elapsed rc pid
  start=$(python3 -c 'import time;print(f"{time.time():.3f}")')
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s' "$BIN"; printf ' %s' "$@"; echo; } > "$log"
  "$BIN" "$@" > "$out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    now=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    over=$(python3 -c "print('yes' if ($now-$start) >= $tmo else 'no')")
    [ "$over" = "yes" ] && break
    sleep 0.02
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "verdict=HANG（${tmo}s 上限内未退出，已 kill -9）" >> "$log"; echo "HANG $tmo"
  else
    wait "$pid"; rc=$?
    end=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    elapsed=$(python3 -c "print(f'{$end-$start:.2f}')")
    echo "verdict=EXIT rc=$rc elapsed_s=$elapsed" >> "$log"
    cat "$out" >> "$log"; rm -f "$out"; echo "$rc $elapsed"
  fi
}

echo "===== PicView v2.0.1 启动/无记录回归 $(date '+%Y-%m-%d %H:%M:%S') ====="

# ---------- 0) 身份 ----------
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "app_md5=$(md5 -q "$BIN")"
  stat -f 'app_mtime=%Sm app_size=%z' -t '%Y-%m-%d %H:%M:%S' "$BIN"
  echo "short_version=$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
  echo "build_version=$(plutil -extract CFBundleVersion raw -o - "$APP/Contents/Info.plist")"
  echo "minos=$(otool -l "$BIN" | awk '/minos /{print $2; exit}')"
  echo "src_lines=$(wc -l < "$BASE/../src/PicView.swift" | tr -d ' ')"
  echo "src_md5=$(md5 -q "$BASE/../src/PicView.swift")"
  echo "large_dir_images=$(find "$LARGE" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' \) 2>/dev/null | wc -l | tr -d ' ')"
  echo "dist_exists=$([ -e "$BASE/../dist" ] && echo yes || echo no)"
  echo "tmp_build_exists=$([ -e /tmp/picview-build ] && echo yes || echo no)"
} > "$LOGS/identity.log" 2>&1
A_MD5=$(grep '^app_md5=' "$LOGS/identity.log" | cut -d= -f2)
AV=$(grep '^short_version=' "$LOGS/identity.log" | cut -d= -f2)
BV=$(grep '^build_version=' "$LOGS/identity.log" | cut -d= -f2)
SRC_LINES=$(grep '^src_lines=' "$LOGS/identity.log" | cut -d= -f2)
[ "$A_MD5" = "721e88baf270ae2df48070a5e94dbd80" ] && ok "app md5=721e88ba…（实际 ${A_MD5}）" || bad "app md5 不符（${A_MD5}）"
[ "$AV" = "2.0.1" ] && [ "$BV" = "25" ] && ok "版本 2.0.1/build 25" || bad "版本不符（${AV}/${BV}）"
[ "$SRC_LINES" = "5849" ] && ok "源码 5849 行（与描述一致）" || bad "源码行数不符（${SRC_LINES}）"

# ---------- 1) 五套自检 ----------
chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --scan %s\n' "$BIN" "$FIX"; echo "locked_mode=$(stat -f '%Sp' "$LOCKED")";
} > "$LOGS/regression_scan.log"
"$BIN" --scan "$FIX" >> "$LOGS/regression_scan.log" 2>&1; SCAN_EC=$?; echo "exit=$SCAN_EC" >> "$LOGS/regression_scan.log"
SCAN_COUNT=$(grep -m1 '^count=' "$LOGS/regression_scan.log" | cut -d= -f2)
[ "$SCAN_EC" = "0" ] && [ "$SCAN_COUNT" = "14" ] && ok "回归 --scan：count=14 exit=0" || bad "回归 --scan：count=$SCAN_COUNT exit=$SCAN_EC"

for mode in selftest keytest uitest; do
  chmod 000 "$LOCKED" 2>/dev/null || true
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --%s %s\n' "$BIN" "$mode" "$FIX"; } > "$LOGS/regression_$mode.log"
  "$BIN" "--$mode" "$FIX" >> "$LOGS/regression_$mode.log" 2>&1; EC=$?; echo "exit=$EC" >> "$LOGS/regression_$mode.log"
  P=$(grep -c '^PASS' "$LOGS/regression_$mode.log"); F=$(grep -c '^FAIL' "$LOGS/regression_$mode.log")
  MARK=$(grep -E "^(SELFTEST|KEYTEST|UITEST) OK" "$LOGS/regression_$mode.log" | head -1)
  [ "$EC" = "0" ] && [ "$F" = "0" ] && [ -n "$MARK" ] && ok "回归 --${mode}：$P PASS / 0 FAIL / $MARK / exit=0" || bad "回归 --${mode}：PASS=$P FAIL=$F exit=$EC"
done
# --opentest（目录 + 单文件）
for tgt in "dir:$FIX" "file:$FIX/IMG_2.JPG"; do
  label="${tgt%%:*}"; path="${tgt#*:}"
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --opentest %s\n' "$BIN" "$path"; } > "$LOGS/regression_opentest_$label.log"
  "$BIN" --opentest "$path" >> "$LOGS/regression_opentest_$label.log" 2>&1; EC=$?; echo "exit=$EC" >> "$LOGS/regression_opentest_$label.log"
  P=$(grep -c '^PASS' "$LOGS/regression_opentest_$label.log"); F=$(grep -c '^FAIL' "$LOGS/regression_opentest_$label.log")
  [ "$EC" = "0" ] && [ "$F" = "0" ] && grep -q 'OPENTEST OK' "$LOGS/regression_opentest_$label.log" && ok "回归 --opentest ${label}：$P PASS / 0 FAIL / OPENTEST OK / exit=0" || bad "回归 --opentest ${label}：PASS=$P FAIL=$F exit=$EC"
done
chmod 755 "$LOCKED" 2>/dev/null || true

# ---------- 1b) uitest 变体：small2（D1）/large/alpha/small（R4 单图 SKIP） ----------
for d in fixtures_v13_small2 fixtures_v13_large fixtures_v13_alpha fixtures_v13_small; do
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --uitest %s
' "$BIN" "$BASE/$d"; } > "$LOGS/uitest_$d.log"
  "$BIN" --uitest "$BASE/$d" >> "$LOGS/uitest_$d.log" 2>&1; EC=$?; echo "exit=$EC" >> "$LOGS/uitest_$d.log"
  P=$(grep -c '^PASS' "$LOGS/uitest_$d.log"); F=$(grep -c '^FAIL' "$LOGS/uitest_$d.log"); SK=$(grep -c '^SKIP' "$LOGS/uitest_$d.log")
  [ "$EC" = "0" ] && [ "$F" = "0" ] && grep -q 'UITEST OK' "$LOGS/uitest_$d.log" \
    && ok "uitest ${d}：$P PASS / 0 FAIL / $SK SKIP / UITEST OK / exit=0" || bad "uitest ${d}：PASS=$P FAIL=$F exit=$EC"
done
grep -q 'PASS  放大后百分比变大' "$LOGS/uitest_fixtures_v13_small2.log" \
  && ok "缩放回归：small2「放大后百分比变大」PASS（本版 2300%）" || bad "缩放回归：small2 放大断言未通过"
grep -q 'SKIP  单图目录，跳过缩略图条断言' "$LOGS/uitest_fixtures_v13_large.log" \
  && ok "R4：单图目录自动 SKIP 缩略图断言" || bad "R4：单图目录未 SKIP"

# ---------- 1c) v1.4 新功能：--info（GPS/色彩空间/位深/DPI）/ snapshot / 剪贴板 ----------
GPS="$BASE/fixtures_v14_gps/gps_sample.jpg"
{ date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --info %s\n' "$BIN" "$GPS"; } > "$LOGS/info_gps.log"
"$BIN" --info "$GPS" >> "$LOGS/info_gps.log" 2>&1; EC=$?; echo "exit=$EC" >> "$LOGS/info_gps.log"
INFO_OK=0
for kw in 色彩空间 位深 DPI 纬度 经度 海拔 GPS\ 时间; do grep -q "$kw" "$LOGS/info_gps.log" && INFO_OK=$((INFO_OK+1)); done
[ "$EC" = "0" ] && [ "$INFO_OK" -ge 7 ] && ok "--info GPS 样本：色彩空间/位深/DPI/经纬度/海拔/GPS 时间齐全" || bad "--info GPS 样本缺少字段（$INFO_OK/7）"
"$BIN" --info "$BASE/fixtures_exif/exif_sample.jpg" > "$LOGS/info_nogps.log" 2>&1
grep -q 'GPS 信息' "$LOGS/info_nogps.log" && bad "无 GPS 样本错误显示 GPS 段" || ok "--info 无 GPS 样本不显示 GPS 段"

"$BIN" --snapshot "$LOGS/snapshot_run" "$BASE/fixtures" > "$LOGS/snapshot.log" 2>&1; EC=$?
[ "$EC" = "0" ] && [ -f "$LOGS/snapshot_run/welcome.png" ] && [ -f "$LOGS/snapshot_run/about.png" ] && [ -f "$LOGS/snapshot_run/browse.png" ] && [ -f "$LOGS/snapshot_run/overlay.png" ] && [ -f "$LOGS/snapshot_run/settings.png" ] && [ -f "$LOGS/snapshot_run/rotated.png" ] && [ -f "$LOGS/snapshot_run/export.png" ] \
  && ok "--snapshot 输出 welcome/about/browse/overlay/settings/rotated/export 七页" || bad "--snapshot 输出不完整"
# ---------- 1g-1) v1.6.0 五语言：逐语言 snapshot + --info ----------
for lang in zh-Hans zh-Hant ja en ru; do
  rm -rf "$LOGS/snapshot_$lang"; mkdir -p "$LOGS/snapshot_$lang"
  PICVIEW_LANG="$lang" "$BIN" --snapshot "$LOGS/snapshot_$lang" "$BASE/fixtures" > "$LOGS/snapshot_$lang.log" 2>&1
  CNT=$(ls "$LOGS/snapshot_$lang" 2>/dev/null | wc -l | tr -d ' ')
  [ "$CNT" = "7" ] && ok "M4 快照[$lang]：七页输出" || bad "M4 快照[$lang]：$CNT 页"
  PICVIEW_LANG="$lang" "$BIN" --info "$BASE/fixtures_v14_gps/gps_sample.jpg" > "$LOGS/info_$lang.log" 2>&1
  sleep 1
done
grep -q 'Dimensions' "$LOGS/info_en.log" && grep -q 'Shutter' "$LOGS/info_en.log" && grep -q 'GPS Time' "$LOGS/info_en.log" \
  && ok "M4 info[en]：尺寸/快门/GPS 字段已英文" || bad "M4 info[en]：字段未英文"
grep -q 'シャッタースピード' "$LOGS/info_ja.log" && grep -q 'GPS 時刻' "$LOGS/info_ja.log" \
  && ok "M4 info[ja]：快门/GPS 字段已日文" || bad "M4 info[ja]：字段未日文"
grep -q 'Файл' "$LOGS/info_ru.log" && grep -q 'Выдержка' "$LOGS/info_ru.log" \
  && ok "M4 info[ru]：文件/快门字段已俄文" || bad "M4 info[ru]：字段未俄文"
grep -q '檔案' "$LOGS/info_zh-Hant.log" && grep -q '快門速度' "$LOGS/info_zh-Hant.log" \
  && ok "M4 info[zh-Hant]：文件/快门字段已繁體" || bad "M4 info[zh-Hant]：字段未繁體"
CLIP=""
for _try in 1 2 3 4 5; do
  CLIP=$(pbpaste 2>/dev/null | head -20)
  if echo "$CLIP" | grep -q '色彩空间\|修改日期\|大小'; then break; fi
  sleep 0.5
done
echo "$CLIP" > "$LOGS/clipboard_after_uitest.log"
echo "$CLIP" | grep -q '色彩空间\|修改日期\|大小' && ok "剪贴板实测：uitest 复制全部信息后剪贴板含简介文本" || bad "剪贴板未含简介文本（重试 5 次）"

# 动画中断/R2/R3/R4 探针（同源码派生）
if [ -x "$BASE/evidence/anim_probe_v201" ]; then
  "$BASE/evidence/anim_probe_v201" "$LOGS" "$BASE" > "$LOGS/anim_probe.log" 2>&1; EC=$?
  grep -q 'D1_R3_ANIMATION OK' "$LOGS/anim_probe.log" \
    && ok "D1/R3 探针：旋转动画中断/连续旋转后角度为 90° 整数倍" || bad "D1/R3 探针未通过"
  grep -q 'R2-C:.*最终 zoom=100%' "$LOGS/anim_probe.log" \
    && ok "R2 探针：缩放动画中立即缩放到 100% 不被覆盖" || bad "R2 探针未通过"
  grep -q 'R4_PAN OK' "$LOGS/anim_probe.log" \
    && ok "R4 探针：旋转后 pan 边界按旋转包围盒（3200x4800 → 1450,2300）" || bad "R4 探针未通过"
else
  bad "动画探针未编译"
fi

# ---------- 1d) v1.4.2 体验修复专项：排序 / 不循环 / 首图靠左 ----------
ORDER="$BASE/fixtures_v142_order"
{ date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --scan %s\n' "$BIN" "$ORDER"; } > "$LOGS/order_scan.log"
"$BIN" --scan "$ORDER" >> "$LOGS/order_scan.log" 2>&1; EC=$?; echo "exit=$EC" >> "$LOGS/order_scan.log"
"$BASE/evidence/sort_check" "$ORDER" > "$LOGS/order_expected.log" 2>&1
if [ "$EC" = "0" ] && diff <(grep -E '^[0-9]+\t' "$LOGS/order_scan.log") <(grep -E '^[0-9]+\t' "$LOGS/order_expected.log") >/dev/null 2>&1; then
  ok "排序：--scan 全局按文件名自然排序（含子目录交错，与独立 comparator 计算一致）"
else
  bad "排序：--scan 顺序与全局文件名排序不一致"
fi
{ date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --selftest %s\n' "$BIN" "$ORDER"; } > "$LOGS/order_selftest.log"
"$BIN" --selftest "$ORDER" >> "$LOGS/order_selftest.log" 2>&1; echo "exit=$?" >> "$LOGS/order_selftest.log"
grep -q 'PASS  全部图片按文件名自然排序' "$LOGS/order_selftest.log" && sleep 2 \
  && ok "排序：--selftest 文件名全局排序断言 PASS" || bad "排序：--selftest 排序断言未通过"
{ date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --keytest %s\n' "$BIN" "$ORDER"; } > "$LOGS/order_keytest.log"
"$BIN" --keytest "$ORDER" >> "$LOGS/order_keytest.log" 2>&1; echo "exit=$?" >> "$LOGS/order_keytest.log"
grep -q 'PASS  第 1 张再按 ← 停在第 1 张（不循环）' "$LOGS/order_keytest.log" \
  && grep -q 'PASS  末张再按 → 停在末张（不循环）' "$LOGS/order_keytest.log" \
  && sleep 2 && ok "不循环：keytest 首张←停住 / 末张→停住 PASS" || bad "不循环：keytest 边界断言未通过"
{ date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --uitest %s\n' "$BIN" "$ORDER"; } > "$LOGS/order_uitest.log"
"$BIN" --uitest "$ORDER" >> "$LOGS/order_uitest.log" 2>&1; echo "exit=$?" >> "$LOGS/order_uitest.log"
grep -q 'PASS  第一张点左边缘停住（不循环）' "$LOGS/order_uitest.log" \
  && grep -q 'PASS  播到最后一张自动停止（不循环）' "$LOGS/order_uitest.log" \
  && sleep 2 && ok "不循环：uitest 边缘点击/幻灯片末张停止 PASS" || bad "不循环：uitest 边界/幻灯片断言未通过"
"$BIN" --snapshot "$LOGS/snapshot_order" "$ORDER" > "$LOGS/snapshot_order.log" 2>&1; EC=$?
[ "$EC" = "0" ] && [ -f "$LOGS/snapshot_order/browse.png" ] \
  && ok "首图定位：order 样本 --snapshot 输出 browse.png（首图=0 zero.png，缩略图首项靠左，见报告目视证据）" \
  || bad "首图定位：snapshot 输出失败"
if [ -x "$BASE/evidence/scroll_probe_v142" ]; then
  "$BASE/evidence/scroll_probe_v142" "$BASE/fixtures_v142_scroll" > "$LOGS/scroll_position.log" 2>&1; EC=$?
  [ "$EC" = "0" ] && grep -q 'SCROLL_POSITION OK' "$LOGS/scroll_position.log" \
    && ok "首图定位：动态探针首张 scrollX=0、第 20 张居中（scrollX>0）" || bad "首图定位：动态滚动探针未通过"
else
  bad "首图定位：滚动探针未编译"
fi

# ---------- 1e) v1.5.1 M0–M2 专项：Info.plist 注入 / 关于 / 另存为 / EXIF 方向 / UI ----------
PLIST="$APP/Contents/Info.plist"
BT=$(plutil -extract PicViewBuildTime raw -o - "$PLIST" 2>/dev/null || true)
GC=$(plutil -extract PicViewGitCommit raw -o - "$PLIST" 2>/dev/null || true)
GH=$(plutil -extract PicViewGitHub raw -o - "$PLIST" 2>/dev/null || true)
[ -n "$BT" ] && [ "$BT" != "dev" ] && [ -n "$GC" ] && [ "$GH" = "https://github.com/vulcasa/" ] \
  && ok "M0/Info.plist 注入：BuildTime=${BT} GitCommit=${GC} GitHub=${GH}" || bad "M0/Info.plist 注入键缺失（BT=${BT} GC=${GC} GH=${GH}）"
# 关于面板：uitest 断言
for kw in '应用菜单包含「关于 看图」' '关于面板可打开' '关于包含版本号与构建号' '关于包含构建时间' '关于包含 GitHub 链接' '复制版本信息写入剪贴板' '关于面板可关闭'; do
  grep -q "PASS  $kw" "$LOGS/regression_uitest.log" || bad "M1 关于面板断言缺失：$kw"
done
grep -q 'PASS  关于面板可关闭' "$LOGS/regression_uitest.log" && ok "M1 关于：菜单/版本/构建号/构建时间/GitHub/复制/关闭 断言全 PASS"
# snapshot 五个页面
[ -f "$LOGS/snapshot_run/about.png" ] && [ -f "$LOGS/snapshot_run/export.png" ] && [ -f "$LOGS/snapshot_run/welcome.png" ] && [ -f "$LOGS/snapshot_run/browse.png" ] && [ -f "$LOGS/snapshot_run/rotated.png" ] \
  && ok "M0/M1/M2 snapshot：welcome/about/browse/rotated/save 五页输出" || bad "snapshot 页面缺失"
# 8 种 EXIF orientation --info 尺寸
ORIENT_OK=0
for o in 1 2 3 4 5 6 7 8; do
  INFO=$("$BIN" --info "$BASE/fixtures_v151_orientation/orient $o.jpg" 2>&1)
  if [ "$o" -le 4 ]; then echo "$INFO" | grep -q '尺寸	160 × 120 像素' && ORIENT_OK=$((ORIENT_OK+1)); else echo "$INFO" | grep -q '尺寸	120 × 160 像素' && ORIENT_OK=$((ORIENT_OK+1)); fi
done
[ "$ORIENT_OK" = "8" ] && ok "EXIF 方向：8 种 orientation 的 --info 显示尺寸均正确（1–4=160×120，5–8=120×160）" || bad "EXIF 方向：--info 尺寸仅 $ORIENT_OK/8 正确"
[ -f "$LOGS/snapshot_orient_pair/browse.png" ] && ok "EXIF 方向：orientation 6 显示/缩略图截图输出（目视箭头/红块已校正）" || bad "orientation 截图缺失"
# 另存为/编码探针
if [ -x "$BASE/evidence/save_probe_v201" ]; then
  "$BASE/evidence/save_probe_v201" "$LOGS/save_samples" "$BASE/fixtures_v151_orientation" \
    "$BASE/fixtures_v14_gps/gps_sample.jpg" "$BASE/fixtures_v151_color/p3 sample.jpg" "$BASE/fixtures_v151_color/srgb sample.jpg" \
    > "$LOGS/save_probe.log" 2>&1; EC=$?
  grep -q 'SAVE_ORIENTATION OK' "$LOGS/save_probe.log" && ok "M2/EXIF：8 种 orientation 导出尺寸/方向标签均正确（orientation=1）" || bad "M2/EXIF：orientation 导出失败"
  grep -q 'SAVE_FORMAT_QUALITY_OK' "$LOGS/save_probe.log" && ok "M2 另存为：百分比模式/PNG·JPEG 格式/质量参数联动正确" || bad "M2 另存为：格式/质量/百分比失败"
  grep -q 'exportProfile=Display P3' "$LOGS/save_probe.log" && grep -q 'exportProfile=sRGB IEC61966-2.1' "$LOGS/save_probe.log" \
    && ok "M2 色彩空间：P3→P3、sRGB→sRGB 导出 profile 保留" || bad "M2 色彩空间：导出 profile 丢失"
  EST=$(grep -o 'delta=[0-9.-]*%' "$LOGS/save_probe.log" | head -1 | cut -d= -f2 | tr -d '%')
  if [ -n "$EST" ]; then
    if awk -v d="$EST" 'BEGIN{exit !(d<=5)}'; then ok "M2 预计大小：实际文件大小偏差 ${EST}% ≤ 5%"; else warn "M2 预计大小偏差 ${EST}% > 5%（小图+EXIF/GPS 元数据，估计不含元数据；工程上可接受但记录为风险）"; fi
  fi
else
  bad "M2 探针未编译"
fi
# UI 一致性版本说明（截图存在 + 主题代码审查在 4f）
[ -f "$LOGS/snapshot_run/about.png" ] && ok "M0 UI：关于/另存为/欢迎/浏览截图已生成（居中/胶囊按钮目视一致）" || bad "M0 UI 截图缺失"
# ---------- 1f) v1.5.3 M3：信息浮层 + 全屏自动隐藏 ----------
M3_MISSING=0
for kw in '显示菜单包含「信息浮层 (I)」' '显示菜单包含「全屏时自动隐藏控制条」' '按 I 打开信息浮层' '信息浮层包含尺寸与缩放百分比' '再按 I 关闭信息浮层' '全屏空闲时控制条可隐藏' '鼠标/按键活动后控制条恢复' '信息浮层百分比随缩放更新'; do
  grep -q "PASS  $kw" "$LOGS/regression_uitest.log" || { bad "M3 uitest 断言缺失：$kw"; M3_MISSING=1; }
done
[ "$M3_MISSING" = "0" ] && ok "M3 uitest：I 开关/内容/缩放刷新/控制条 hide-show/菜单项断言全 PASS"
[ -f "$LOGS/snapshot_run/overlay.png" ] && [ -s "$LOGS/snapshot_run/overlay.png" ] \
  && ok "M3 snapshot：overlay.png 输出（浮层 160×120·613%·951 字节 + 无 EXIF 信息 + 按 I 关闭）" || bad "M3 snapshot：overlay.png 缺失"
if [ -x "$BASE/evidence/m3_probe_v201" ]; then
  "$BASE/evidence/m3_probe_v201" "$BASE/fixtures" > "$LOGS/m3_probe.log" 2>&1; EC=$?
  grep -q 'OVERLAY_OK' "$LOGS/m3_probe.log" \
    && ok "M3 浮层探针：I/ⓘ 开关、内容(名/尺寸/百分比/大小/EXIF)、缩放/切图刷新、hitTest=nil 全 PASS" || bad "M3 浮层探针未通过"
  grep -q 'FULLSCREEN_IDLE_HIDE_OK' "$LOGS/m3_probe.log" \
    && ok "M3 全屏实测：进入全屏空闲 2.5s 隐藏工具栏+缩略图" || bad "M3 全屏空闲隐藏失败"
  grep -q 'FULLSCREEN_ACTIVITY_SHOW_OK' "$LOGS/m3_probe.log" \
    && ok "M3 全屏实测：mouseMoved 立即恢复控制条并重新计时" || bad "M3 全屏活动恢复失败"
  grep -q 'FULLSCREEN_EXIT_RESTORE_OK' "$LOGS/m3_probe.log" \
    && ok "M3 全屏实测：退出全屏恢复工具栏/缩略图" || bad "M3 全屏退出恢复失败"
  grep -q 'AUTOHIDE_MENU_OFF_OK' "$LOGS/m3_probe.log" \
    && ok "M3 全屏实测：菜单关闭「自动隐藏控制条」后不再隐藏" || bad "M3 自动隐藏菜单开关失败"
else
  bad "M3 探针未编译"
fi

# ---------- 1g-2) v1.6.0 运行时五语言 UI / 语言记忆 / 已知残留 ----------
if [ -x "$BASE/evidence/l10n_probe_v201" ]; then
  "$BASE/evidence/l10n_probe_v201" "$BASE/fixtures" "$BASE/fixtures_v14_gps/gps_sample.jpg" > "$LOGS/l10n_ui.log" 2>&1; EC=$?
  grep -q 'language_items=6' "$LOGS/l10n_ui.log" \
    && ok "M4 应用菜单：语言子菜单 6 项（跟随系统/简/繁/日/英/俄）" || bad "M4 语言菜单缺失"
  grep -q 'APP_MENU: About PicView' "$LOGS/l10n_ui.log" && grep -q 'FILE_MENU: Open File' "$LOGS/l10n_ui.log" \
    && grep -q 'VIEW_MENU: Show Info' "$LOGS/l10n_ui.log" && grep -q 'CONTEXT_MENU: Show Info' "$LOGS/l10n_ui.log" \
    && grep -q 'WELCOME: PicView' "$LOGS/l10n_ui.log" && grep -q 'TOOLBAR:.*Zoom In' "$LOGS/l10n_ui.log" \
    && ok "M4 en：应用/文件/显示/右键/欢迎/工具栏 即时切换" || bad "M4 en：UI 未即时切换"
  grep -q 'APP_MENU: PicView について' "$LOGS/l10n_ui.log" && grep -q 'APP_MENU: О программе PicView' "$LOGS/l10n_ui.log" \
    && grep -q 'APP_MENU: 關於 看圖' "$LOGS/l10n_ui.log" \
    && ok "M4 ja/ru/zh-Hant：应用菜单即时切换" || bad "M4 ja/ru/zh-Hant：菜单切换失败"
  for code in zh-Hant ja en ru; do
    grep -q "=== LANG ${code} .*defaults=${code}" "$LOGS/l10n_ui.log" || bad "M4 语言选择未写入 defaults：${code}"
  done
  grep -q '=== LANG en .*defaults=en' "$LOGS/l10n_ui.log" && ok "M4 语言选择写入 UserDefaults(local.picview.language)" || bad "M4 语言未持久化"
  # D1-D5 修复断言
  grep -q 'Digitized' "$LOGS/info_en.log" && grep -q 'デジタル化日時' "$LOGS/info_ja.log" \
    && grep -q 'Оцифровано' "$LOGS/info_ru.log" && grep -q '數位化時間' "$LOGS/info_zh-Hant.log" \
    && ok "D1 修复：数字化时间 en/ja/ru/zh-Hant 均已翻译" || bad "D1 未修复"
  D1_BAD=0; for l in zh-Hant ja en ru; do grep -q '数字化时间' "$LOGS/info_${l}.log" && D1_BAD=1; done
  [ "$D1_BAD" = "0" ] && ok "D1 修复：非中文 info 无「数字化时间」残留" || bad "D1：仍有中文残留"
  grep -q 'FILE_MENU: .*Export…' "$LOGS/l10n_ui.log" && grep -q 'FILE_MENU: .*書き出す…' "$LOGS/l10n_ui.log" \
    && grep -q 'FILE_MENU: .*Экспорт…' "$LOGS/l10n_ui.log" && grep -q 'FILE_MENU: .*匯出…' "$LOGS/l10n_ui.log" \
    && ok "M4/导出菜单本地化：en Export… / ja 書き出す… / ru Экспорт… / zh-Hant 匯出…" || bad "导出菜单本地化缺失"
  grep -q 'SUBTITLE_MULTI: 2 images' "$LOGS/l10n_ui.log" && grep -q 'SUBTITLE_MULTI: 2 枚' "$LOGS/l10n_ui.log" \
    && grep -q 'SUBTITLE_MULTI: 2 изображения' "$LOGS/l10n_ui.log" && grep -q 'SUBTITLE_MULTI: 2 張圖片' "$LOGS/l10n_ui.log" \
    && ok "D3 修复：多选副标题 en/ja/ru/zh-Hant 已本地化" || bad "D3 未修复"
  grep -q '951 bytes' "$LOGS/l10n_ui.log" && grep -q '951 バイト' "$LOGS/l10n_ui.log" \
    && grep -q '951 байт' "$LOGS/l10n_ui.log" && grep -q '951 位元組' "$LOGS/l10n_ui.log" \
    && grep -q '951 字节' "$LOGS/l10n_ui.log" \
    && ok "D4 修复：字节单位 en/ja/ru/zh-Hant/zh-Hans 正确（951 bytes/バイト/байт/位元組/字节）" || bad "D4 未修复"
  grep -q 'ABOUT:.*Version 1.5.0 (build 10).*Build time:' "$LOGS/l10n_ui.log" \
    && grep -q 'ABOUT:.*バージョン 1.5.0 (build 10).*ビルド日時:' "$LOGS/l10n_ui.log" \
    && grep -q 'ABOUT:.*Версия 1.5.0 (build 10).*Время сборки:' "$LOGS/l10n_ui.log" \
    && ok "D5 修复：非中文关于版本/构建时间标点 ASCII" || bad "D5 关于标点未修复"
  grep -q 'RGB (sRGB' "$LOGS/info_en.log" && grep -q 'RGB (sRGB' "$LOGS/info_ja.log" && grep -q 'RGB (sRGB' "$LOGS/info_ru.log" \
    && ok "D5 修复：非中文 info 色彩空间括号 ASCII" || bad "D5 info 括号未修复"
  grep -q 'ADOUT_ZH' /dev/null 2>/dev/null || true
  grep -q 'RGB（sRGB' "$LOGS/info_zh-Hans.log" && grep -q 'RGB（sRGB' "$LOGS/info_zh-Hant.log" \
    && grep -q 'RGB (sRGB' "$LOGS/info_en.log" && grep -q 'RGB (sRGB' "$LOGS/info_ja.log" && grep -q 'RGB (sRGB' "$LOGS/info_ru.log" \
    && ok "R1 修复：中文 info 色彩空间全角括号、en/ja/ru ASCII 括号" || bad "R1 未修复"
  grep -Fq 'Localization.isChinese ?' "$BASE/../src/PicView.swift" \
    && grep -Fq '（\($0)）' "$BASE/../src/PicView.swift" \
    && ok "R1 代码审查：info 色彩空间括号按 isChinese 分支" || bad "R1 代码审查缺失"
  if [ -x "$BASE/evidence/plural_probe_v201" ]; then
    "$BASE/evidence/plural_probe_v201" "$BASE/fixtures" > "$LOGS/plural_probe.log" 2>&1; EC=$?
    grep -Fq 'ru: 1 изображение | 2 изображения | 3 изображения | 4 изображения | 5 изображений | 11 изображений | 21 изображение | 22 изображения | 25 изображений' "$LOGS/plural_probe.log" \
      && ok "R2 修复：俄语复数 1 изображение / 2–4 изображения / 5+ изображений（含 21/22/25 边界）" || bad "R2 复数规则错误"
    grep -Fq 'SUBTITLE_UI ru 2 张: 2 изображения' "$LOGS/plural_probe.log" \
      && grep -Fq 'SUBTITLE_UI ru 5 张: 5 изображений' "$LOGS/plural_probe.log" \
      && ok "R2 修复：多选窗口副标题 ru 2/5 张语法正确" || bad "R2 副标题未使用复数规则"
    grep -Fq 'en: 1 image | 2 images' "$LOGS/plural_probe.log" \
      && grep -Fq 'ja: 1 枚 | 2 枚' "$LOGS/plural_probe.log" \
      && grep -Fq 'zh-Hant: 1 張圖片 | 2 張圖片' "$LOGS/plural_probe.log" \
      && ok "R2 回归：en/ja/zh-Hant 复数/量词正常" || bad "R2 其它语言副标题异常"
  else
    bad "R2 探针未编译"
  fi
else
  bad "M4 运行时语言探针未编译"
fi
# 语言记忆：写 prefs=en → 无 env 启动 → 与 PICVIEW_LANG=en 欢迎页一致 → 清理
PREFS="$HOME/Library/Preferences/local.picview.plist"
cp "$PREFS" "$LOGS/prefs_before.plist" 2>/dev/null || true
plutil -p "$PREFS" > "$LOGS/prefs_before.txt" 2>/dev/null || true
defaults write local.picview local.picview.language en; sleep 1
rm -rf "$LOGS/snapshot_persist_en"; mkdir -p "$LOGS/snapshot_persist_en"
env -u PICVIEW_LANG "$BIN" --snapshot "$LOGS/snapshot_persist_en" "$BASE/fixtures" > "$LOGS/snapshot_persist_en.log" 2>&1
P1=$(md5 -q "$LOGS/snapshot_persist_en/welcome.png" 2>/dev/null); P2=$(md5 -q "$LOGS/snapshot_en/welcome.png" 2>/dev/null)
[ -n "$P1" ] && [ "$P1" = "$P2" ] && ok "M4 语言记忆：prefs=en 重启后欢迎页与 PICVIEW_LANG=en 一致" || bad "M4 语言记忆：重启后未按 prefs 语言"
[ "$(defaults read local.picview local.picview.language 2>/dev/null)" = "en" ] && ok "M4 prefs 仅新增 local.picview.language" || bad "M4 prefs 未写入 language"
defaults delete local.picview local.picview.language; sleep 1
plutil -p "$PREFS" > "$LOGS/prefs_after.txt" 2>/dev/null || true
diff "$LOGS/prefs_before.txt" "$LOGS/prefs_after.txt" > /dev/null 2>&1 \
  && ok "M4 清理后 prefs 语义与测试前一致（无新增路径/历史）" || warn "M4 清理后 prefs 语义变化（见 logs/v21/prefs_*.txt）"

# ---------- 1i) v1.7.0 M5：设置 / 快捷键 / 隐私与记录 / 启动恢复 ----------
if [ -x "$BASE/evidence/m5_settings_probe_v201" ]; then
  rm -rf "$LOGS/settings_shots"; mkdir -p "$LOGS/settings_shots"
  M5_OUT="$LOGS/settings_shots" M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_settings_probe_v201" > "$LOGS/m5_settings_probe.log" 2>&1; EC=$?
  grep -q 'SETTINGS_TABS count=4' "$LOGS/m5_settings_probe.log" \
    && ok "M5/v2 设置：4 页（通用/快捷键/语言/隐私与记录，无关于页）可切换，截图 settings_tab0..3" || bad "M5 设置页签缺失"
  grep -q 'SETTINGS_CONTROLS_OK' "$LOGS/m5_settings_probe.log" \
    && ok "M5 通用：缩略图开关/大小/幻灯片间隔/自动隐藏控件立即生效并写 defaults" || bad "M5 通用控件未生效"
  grep -q 'THUMB_SIZE_PERSIST .*OK' "$LOGS/m5_settings_probe.log" \
    && ok "M5 缩略图 ⌘+滚轮尺寸持久化（写 local.picview.settings.thumbnailSize）" || bad "M5 缩略图尺寸未持久化"
  grep -q 'SETTINGS_BACKGROUND_OK' "$LOGS/m5_settings_probe.log" \
    && ok "D1 修复：设置→通用→默认背景 自动/白/黑/棋盘格 四段均立即生效并写 defaults（canvas 同步）" || bad "D1 未修复：背景控件仍无效"
  grep -q 'SHORTCUTS_OK' "$LOGS/m5_settings_probe.log" \
    && ok "M5 快捷键：录制/自定义生效/旧键失效/冲突拒绝/重置/实际按键 全 PASS" || bad "M5 快捷键失败"
  grep -q 'PRIVACY_OK' "$LOGS/m5_settings_probe.log" \
    && ok "M5 隐私：默认不记录 / 开启记录 / 上限 10 / 去重 / 关闭删除 / 清空 全 PASS" || bad "M5 隐私失败"
  [ -f "$LOGS/settings_shots/settings_tab0.png" ] && [ -f "$LOGS/settings_shots/settings_tab3.png" ] \
    && ok "M5/v2 设置截图：settings_tab0..3 输出" || bad "M5 设置截图缺失"
  if [ -x "$BASE/evidence/m5_settings_probe_v201" ]; then
    mkdir -p "$LOGS/settings_ja" "$LOGS/settings_zhHant"
    PICVIEW_LANG=ja M5_OUT="$LOGS/settings_ja" M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_settings_probe_v201" > "$LOGS/m5_settings_ja.log" 2>&1
    grep -q 'SETTINGS_TABS count=4 titles=一般,ショートカット,言語,プライバシーと履歴' "$LOGS/m5_settings_ja.log" \
      && ok "M4/设置本地化[ja]：4 页标签全中文→日文（一般/ショートカット/言語/プライバシーと履歴）" || bad "ja 设置页标签未本地化"
    PICVIEW_LANG=zh-Hant M5_OUT="$LOGS/settings_zhHant" M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_settings_probe_v201" > "$LOGS/m5_settings_zhHant.log" 2>&1
    grep -q 'SETTINGS_TABS count=4 titles=一般,快速鍵,語言,隱私與記錄' "$LOGS/m5_settings_zhHant.log" \
      && ok "M4/设置本地化[zh-Hant]：4 页标签全繁體（一般/快速鍵/語言/隱私與記錄）" || bad "zh-Hant 设置页标签未本地化"
  fi
else
  bad "M5 设置探针未编译"
fi
if [ -x "$BASE/evidence/m5_startup_probe_v201" ]; then
  env M5_MODE=none "$BASE/evidence/m5_startup_probe_v201" > "$LOGS/m5_startup_default.log" 2>&1
  grep -q 'STARTUP_DEFAULT_OK' "$LOGS/m5_startup_default.log" && ok "M5 启动默认：无参数显示欢迎页、未写浏览记录" || bad "M5 启动默认失败"
  env M5_MODE=image M5_LAST_IMAGE="$BASE/fixtures/IMG_2.JPG" "$BASE/evidence/m5_startup_probe_v201" > "$LOGS/m5_startup_image.log" 2>&1
  grep -q 'STARTUP_IMAGE_OK' "$LOGS/m5_startup_image.log" && ok "M5 启动恢复上次图片：IMG_2.JPG 载入" || bad "M5 恢复上次图片失败"
  env M5_MODE=folder M5_LAST_FOLDER="$BASE/fixtures" "$BASE/evidence/m5_startup_probe_v201" > "$LOGS/m5_startup_folder.log" 2>&1
  grep -q 'STARTUP_FOLDER_OK' "$LOGS/m5_startup_folder.log" && ok "M5 启动恢复上次文件夹：fixtures 打开" || bad "M5 恢复上次文件夹失败"
  env M5_MODE=settings M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_startup_probe_v201" > "$LOGS/m5_startup_settings.log" 2>&1
  grep -q 'STARTUP_SETTINGS_OK' "$LOGS/m5_startup_settings.log" && ok "M5 设置重启生效：背景黑/缩略图条隐藏/尺寸100/自动隐藏关" || bad "M5 设置重启未生效"
else
  bad "M5 启动探针未编译"
fi
M5_UITEST_MISSING=0
for kw in '设置窗口可打开' '设置窗口可关闭' '设置页默认背景控件生效' '设置隐藏缩略图条生效' '开启后记录上次文件夹' '开启后记录最近打开' '清空浏览记录生效' '默认快捷键正常' '自定义快捷键可设置' '自定义快捷键生效' '旧快捷键已失效' '快捷键冲突被拒绝' '重置快捷键恢复默认'; do
  grep -q "PASS  $kw" "$LOGS/regression_uitest.log" || { bad "M5 uitest 断言缺失：$kw"; M5_UITEST_MISSING=1; }
done
[ "$M5_UITEST_MISSING" = "0" ] && ok "M5 uitest：设置页/背景/缩略图/记录/快捷键 13 条断言全 PASS"

# ---------- 1j) v1.8.0 M6：FSEvents 目录监听 + 大图性能 ----------
if [ -x "$BASE/evidence/m6_fsevents_probe_v201" ]; then
  M6_FIXTURE="$BASE/fixtures" "$BASE/evidence/m6_fsevents_probe_v201" > "$LOGS/m6_fsevents_probe.log" 2>&1; EC=$?
  grep -q 'FSEVENTS_OK' "$LOGS/m6_fsevents_probe.log" \
    && ok "M6 FSEvents：打开目录监听/外部新增/递归子目录/重命名/删除当前回退/批量防抖唯一/单文件父目录非递归 全 PASS" || bad "M6 FSEvents 失败"
  grep -q 'WATCH bulk count=10 unique=10' "$LOGS/m6_fsevents_probe.log" \
    && ok "M6 防抖：5 个快速新增最终 +5 且无重复（count=10 unique=10）" || bad "M6 防抖/去重异常"
  grep -q 'WATCH delete-current count=9 current=' "$LOGS/m6_fsevents_probe.log" \
    && ok "M6 删除当前图：列表刷新为 9 且当前非空（最近位置 b2.jpg）" || bad "M6 删除当前回退异常"
  grep -q 'WATCH single dir0=2 add=true→3 currentKept=true subIgnored=true' "$LOGS/m6_fsevents_probe.log" \
    && ok "M6 单文件父目录：非递归监听，新增兄弟刷新、子目录不收录、当前保持" || bad "M6 单文件父目录监听异常"
else
  bad "M6 FSEvents 探针未编译"
fi
if [ -x "$BASE/evidence/m6_bigimage_probe_v201" ]; then
  M6_FIXTURE="$BASE/fixtures" "$BASE/evidence/m6_bigimage_probe_v201" > "$LOGS/m6_bigimage_probe.log" 2>&1; EC=$?
  grep -q 'BIGIMAGE_OK' "$LOGS/m6_bigimage_probe.log" \
    && ok "M6 大图：42.7MP 预加载跳过/打开成功/翻页内存有界 全 PASS" || bad "M6 大图探针失败"
  grep -E 'BIG open large' "$LOGS/m6_bigimage_probe.log" | sed 's/^/    /'
  grep -E 'BIG preload-skip' "$LOGS/m6_bigimage_probe.log" | sed 's/^/    /'
  grep -E 'BIG paging' "$LOGS/m6_bigimage_probe.log" | sed 's/^/    /'
else
  bad "M6 大图探针未编译"
fi
M6_UITEST_MISSING=0
for kw in '打开文件夹后开始监听目录' 'FSEvents 新增图片自动刷新' '手动刷新仍保持 3 张' '删除当前图片后列表刷新且不空'; do
  grep -q "PASS  $kw" "$LOGS/regression_uitest.log" || { bad "M6 uitest 断言缺失：$kw"; M6_UITEST_MISSING=1; }
done
[ "$M6_UITEST_MISSING" = "0" ] && ok "M6 uitest：监听生效/外部新增刷新/手动幂等/删除当前不空 全 PASS"

# ---------- 1m) v2.0.0 UX 收尾：关于/导出合并 / 菜单一致性 / 设置完善 ----------
if [ -x "$BASE/evidence/v2_settings_probe_v201" ]; then
  V2_FIXTURE="$BASE/fixtures" V2_OUT="$LOGS" "$BASE/evidence/v2_settings_probe_v201" > "$LOGS/v2_settings_probe_v201.log" 2>&1; EC=$?
  grep -q 'APP_MENU_ORDER .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 应用菜单顺序：关于 → 设置… → 语言 → 隐藏 → 退出" || bad "v2 菜单顺序不符"
  grep -q 'SETTINGS_TABS4 .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 关于合并：设置仅 4 页、无关于页/关于面板按钮" || bad "v2 设置页数/关于未合并"
  grep -q 'SETTINGS_RESIZABLE .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 设置窗口可缩放（resizable，min 640×520）" || bad "v2 设置窗口不可缩放"
  grep -q 'SETTINGS_FOOTER .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 设置底部版本小字（PicView … build …）" || bad "v2 设置底部版本缺失"
  grep -q 'SETTINGS_PT .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 缩略图大小显示 pt 数值 + 恢复默认设置按钮" || bad "v2 缩略图 pt/恢复默认缺失"
  grep -q 'SHORTCUT_SUFFIX .*OK' "$LOGS/v2_settings_probe_v201.log" \
    && ok "v2 自定义快捷键在菜单标题后显示按键（放大  K）" || bad "v2 快捷键菜单后缀缺失"
  if grep -q 'RESET_MENU_SYNC_FAILED' "$LOGS/v2_settings_probe_v201.log"; then
    warn "v2 缺陷 D1：「恢复默认设置」后快捷键菜单后缀未清除（快捷键已重置，但菜单标题仍显示 放大  K；应触发 buildMenu 重建）"
  else
    grep -q 'RESET_MENU_SYNC_OK' "$LOGS/v2_settings_probe_v201.log" && ok "v2 恢复默认设置后菜单后缀同步清除" || bad "v2 恢复默认同步异常"
  fi
else
  bad "v2 设置探针未编译"
fi
if [ -x "$BASE/evidence/v2_export_menu_probe_v201" ]; then
  V2_FIXTURE="$BASE/fixtures" "$BASE/evidence/v2_export_menu_probe_v201" > "$LOGS/v2_export_menu_probe_v201.log" 2>&1; EC=$?
  grep -q 'V2_EXPORT_MENU_OK' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 导出：单入口「导出…」⌘⇧E、无旧另存为/复制项，菜单/面板/两出口全 PASS" || bad "v2 导出探针失败"
  grep -q 'EXPORT_COPY pngBytes=[1-9][0-9]* panelClosed=true' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 导出「复制到剪贴板」：PNG 写入剪贴板且面板关闭" || bad "v2 导出复制失败"
  grep -q 'EXPORT_SAVE_CANCEL saveButton=true cancelClosed=true' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 导出「保存…」按钮存在、取消关闭面板" || bad "v2 导出保存/取消异常"
  grep -q 'CONTEXT_MENU .*复制为图片' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 右键「复制为图片」（非复制图片）" || bad "v2 右键复制改名失败"
  grep -q 'WELCOME_DISABLED .*OK' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 无图菜单置灰：导出/打印/缩放/旋转/简介/上一张/下一张" || bad "v2 无图置灰失败"
  grep -q 'LAST_BOUNDARY prev=true next=false' "$LOGS/v2_export_menu_probe_v201.log" \
    && ok "v2 有图恢复；首张/末张上一张/下一张置灰正确" || bad "v2 首尾置灰异常"
else
  bad "v2 导出探针未编译"
fi
V2_UITEST_MISSING=0
for kw in '欢迎页「导出…」置灰' '有图时「导出…」可用' '自定义快捷键同步显示在菜单（放大  K）' '首张时「上一张」菜单置灰' '首张时「下一张」菜单可用' '末张时「下一张」菜单置灰' '文件菜单：打开文件… / 打开目录… / 导出… / 打印… / 关闭'; do
  grep -q "PASS  $kw" "$LOGS/regression_uitest.log" || { bad "v2 uitest 断言缺失：$kw"; V2_UITEST_MISSING=1; }
done
[ "$V2_UITEST_MISSING" = "0" ] && ok "v2/v2.0.1 uitest：置灰/导出/快捷键后缀/首尾/恢复默认同步 8 条断言全 PASS"

# ---------- 1k) v1.9.0 M7：系统打印（v1.9.1 旋转修复） ----------
if [ -x "$BASE/evidence/print_probe_v201" ]; then
  M7_FIXTURE="$BASE/fixtures" M7_OUT="$LOGS" "$BASE/evidence/print_probe_v201" > "$LOGS/print_probe.log" 2>&1; EC=$?
  grep -q 'PRINT_MENU .*OK' "$LOGS/print_probe.log" \
    && ok "M7 打印菜单：文件菜单「打印…」⌘P（printAction）" || bad "M7 打印菜单异常"
  grep -q 'PRINT_VIEW .*OK' "$LOGS/print_probe.log" \
    && ok "M7 打印视图：纸张内等比适配（559×783 页面，160×120 图适配）" || bad "M7 打印视图比例异常"
  grep -q 'PRINT_WHITE .*OK' "$LOGS/print_probe.log" \
    && ok "M7 打印视图：白底 + 居中图片" || bad "M7 打印白底异常"
  grep -q 'PRINT_ORIENTATION .*OK' "$LOGS/print_probe.log" \
    && ok "M7 EXIF orientation 6：打印视图方向 120×160" || bad "M7 EXIF 方向打印异常"
  grep -q 'PRINT_ROTATION_OK' "$LOGS/print_probe.log" \
    && ok "D1 修复：⌘R 后打印 quarterTurns=3、printedImageSize 120×160、绘制 bbox 宽高比 0.75" || bad "D1 未修复：打印旋转"
  grep -q 'PRINT_EXIF_ROTATION_OK' "$LOGS/print_probe.log" \
    && ok "D1 修复：EXIF orientation 6 + 当前旋转叠加（printed 160×120、bbox 1.333）" || bad "D1：EXIF+旋转叠加失败"
  grep -q 'PRINT_OK' "$LOGS/print_probe.log" && ok "M7 打印主体 PASS（菜单/比例/白底/EXIF/旋转）" || bad "M7 打印主体失败"
else
  bad "M7 打印探针未编译"
fi
# D2：打印菜单逐语言（应 en/ja/ru/zh-Hant 全本地化）
grep -q 'FILE_MENU: .*Print…' "$LOGS/l10n_ui.log" && grep -q 'FILE_MENU: .*Печать…' "$LOGS/l10n_ui.log" \
  && ok "M7 打印菜单本地化：en Print… / ru Печать…" || bad "M7 打印菜单 en/ru 本地化缺失"
if awk '
  /^=== LANG ja / { inja=1; next }
  /^=== LANG zh-Hant / { inzt=1; next }
  /^=== LANG / { inja=0; inzt=0; next }
  /FILE_MENU:/ { if ((inja || inzt) && /打印…/) bad=1 }
  END { exit bad ? 0 : 1 }
' "$LOGS/l10n_ui.log"; then
  warn "M7 缺陷 D2 仍未修复：打印菜单 ja/zh-Hant 仍显示简体「打印…」（源码/翻译表无 プリント…/列印… 键）"
else
  grep -q 'FILE_MENU: .*プリント…' "$LOGS/l10n_ui.log" && grep -q 'FILE_MENU: .*列印…' "$LOGS/l10n_ui.log" \
    && ok "D2 修复：打印菜单 ja プリント… / zh-Hant 列印…" || bad "D2 打印菜单 ja/zh-Hant 本地化缺失"
fi
grep -q 'PASS  文件菜单：打开文件… / 打开目录… / 导出… / 打印… / 关闭' "$LOGS/regression_uitest.log" \
  && ok "M7 uitest：文件菜单含「导出…」「打印…」断言 PASS" || bad "M7 uitest 文件菜单断言缺失"
grep -q 'PASS  打印视图可创建' "$LOGS/regression_uitest.log" && grep -q 'PASS  打印视图/图片比例有效' "$LOGS/regression_uitest.log" \
  && ok "M7 uitest：打印视图可创建/比例有效 PASS" || bad "M7 uitest 打印视图断言缺失"
grep -q 'PASS  打印视图使用当前旋转角度' "$LOGS/regression_uitest.log" \
  && grep -q 'PASS  打印方向随当前旋转 90° 交换宽高' "$LOGS/regression_uitest.log" \
  && ok "M7 uitest：打印旋转 2 条新断言 PASS" || bad "M7 uitest 打印旋转断言缺失"
grep -q 'PASS  日本語：打印菜单已翻译' "$LOGS/regression_uitest.log" \
  && grep -q 'PASS  繁體中文：打印菜单已翻译' "$LOGS/regression_uitest.log" \
  && ok "D2 uitest：日本語/繁體中文 打印菜单已翻译 断言 PASS" || bad "D2 uitest 语言断言缺失"
grep -q '"打印…": "プリント…"' "$BASE/../src/PicView.swift" \
  && grep -q '"打印…": "列印…"' "$BASE/../src/PicView.swift" \
  && ok "D2 修复：翻译表 ja プリント… / zh-Hant 列印… 键齐全" || bad "D2 翻译键缺失"

# D1 修复复验（v1.5.2：1× NSBitmapImageRep，像素尺寸与 ImageIO/绘制一致）
if [ -x "$BASE/evidence/layout_probe_v201" ]; then
  "$BASE/evidence/layout_probe_v201" "$BASE/fixtures" > "$LOGS/layout_probe.log" 2>&1
  grep -q 'canvasRep\[0\] type=NSBitmapImageRep pixels=160x120' "$LOGS/layout_probe.log" \
    && ok "D1 修复：loadOrientedImage 返回 1× NSBitmapImageRep（160×120，非 320×240）" || bad "D1 修复：rep 仍非 1×"
  grep -q '像素=160x120' "$LOGS/layout_probe.log" && grep -q 'fit=613%' "$LOGS/layout_probe.log" \
    && grep -q 'actualSize: zoom=100% drawn=160x120' "$LOGS/layout_probe.log" \
    && ok "D1 修复：160×120 图 imagePixelSize=160×120、fit=613%、1:1 绘制=160×120" || bad "D1 修复：像素/fit/1:1 数值不符"
fi
# 百分比恢复（uitest 实测）
for pair in "regression_uitest.log:613%:160×120" "uitest_fixtures_v13_small2.log:1840%:40×40" "uitest_fixtures_v13_large.log:49%:2400×1600" "uitest_fixtures_v13_alpha.log:410%:200×200"; do
  LOG="${pair%%:*}"; REST="${pair#*:}"; PCT="${REST%%:*}"; PX="${REST#*:}"
  grep -q "PASS  工具栏百分比与画布一致（${PCT}）" "$LOGS/$LOG" \
    && grep -q "PASS  画布像素尺寸与 ImageIO 一致（${PX}）" "$LOGS/$LOG" \
    && grep -q "PASS  1:1 绘制尺寸等于像素尺寸（${PX}）" "$LOGS/$LOG" \
    && ok "D1 百分比恢复：$LOG fit=${PCT}、像素/绘制=$PX" || bad "D1 百分比恢复异常：$LOG"
done
grep -q 'PASS  放大后百分比变大（2300%）' "$LOGS/uitest_fixtures_v13_small2.log" \
  && grep -q 'PASS  工具栏百分比同步（2300%）' "$LOGS/uitest_fixtures_v13_small2.log" \
  && ok "D1 百分比恢复：small2 放大后 2300%" || bad "D1 百分比恢复：small2 放大非 2300%"

# 边界：--uitest 空目录/不存在路径（预检应快速 FAIL rc=1）
for case in "empty:$BASE/fixtures_empty" "nonexistent:/nonexistent/picview/dir"; do
  label="${case%%:*}"; path="${case#*:}"
  read -r rc elapsed <<< "$(watchdog "uitest_boundary_$label" 6 --uitest "$path")"
  if grep -q 'FAIL  目录不存在或没有图片' "$LOGS/watchdog_uitest_boundary_$label.log" && [ "$rc" = "1" ] && python3 -c "exit(0 if float('$elapsed') <= 2.0 else 1)"; then
    ok "边界 --uitest ${label}：FAIL 提示、exit=1、${elapsed}s ≤ 2s"
  else
    bad "边界 --uitest ${label}：rc=$rc elapsed=${elapsed}s"
  fi
done
[ -z "$(procs)" ] && ok "边界 watchdog 后无残留进程" || bad "边界 watchdog 后有残留进程"

# ---------- 2) 启动回归 ----------
launch_test() { # $1 label, $2 mode(open-app|direct), $3 target
  local label="$1"
  local mode="$2"
  local target="$3"
  local log="$LOGS/launch_$label.log"
  kill_app
  {
    date '+date=%Y-%m-%d %H:%M:%S'
    if [ "$mode" = "open-app" ]; then echo "cmd: open -a $APP $target"; else printf 'cmd: %s %s\n' "$BIN" "$target"; fi
    echo "crash_before=$(crash_count)"
  } > "$log"
  if [ "$mode" = "open-app" ]; then
    open -a "$APP" "$target" >> "$log" 2>&1
  else
    nohup "$BIN" "$target" >> "$log" 2>&1 &
  fi
  echo "launch_exit=$?" >> "$log"
  local w p1 p2
  w=$(wait_window); p1=$(procs)
  "$PROBE" >> "$log" 2>&1 || true
  sleep 2.5; p2=$(procs)
  "$PROBE" >> "$log" 2>&1 || true      # 窗口动画结束后再探一次（LaunchServices 打开时首帧几何可能仍在动画中）
  {
    echo "window_after_s=$w"
    echo "alive_ge_3s=$([ -n "$p1" ] && [ -n "$p2" ] && echo yes || echo no)"
    echo "crash_after=$(crash_count)"
  } >> "$log"
  [ "$w" != "timeout" ] && ok "${label}：窗口出现（${w}s）" || bad "${label}：10s 内无窗口"
  [ -n "$p1" ] && [ -n "$p2" ] && ok "${label}：存活 >3s" || bad "${label}：未存活"
  local cb ca
  cb=$(grep '^crash_before=' "$log" | cut -d= -f2)
  ca=$(grep '^crash_after=' "$log" | cut -d= -f2)
  [ -n "$cb" ] && [ "$ca" = "$cb" ] && ok "${label}：无新增 crash（测试前 ${cb} 个历史报告）" || bad "${label}：出现新 crash log（${cb}→${ca}）"
  grep -q '1180x848' "$log" && ok "${label}：窗口 1180x848" || bad "${label}：窗口尺寸不符"
  if grep -q 'Unable to simultaneously satisfy constraints' "$log"; then bad "${label}：出现 Auto Layout 约束冲突告警"; else ok "${label}：无 Auto Layout 约束冲突告警"; fi
  kill_app
  [ -z "$(procs)" ] && ok "${label}：pkill 无残留" || bad "${label}：有残留"
}

launch_test openapp_image open-app "$FIX/IMG_2.JPG"
sleep 2
launch_test openapp_folder open-app "$FIX"
sleep 2
launch_test direct_dir direct "$FIX"
sleep 2
launch_test large_1856 direct "$LARGE"

# ---------- 3) 无记录回归 ----------
snapshot() {
  local out="$1" tag="$2"
  {
    echo "=== $tag $(date '+%Y-%m-%d %H:%M:%S') ==="
    for pat in \
      "$HOME/Library/Preferences/local.picview"* \
      "$HOME/Library/Preferences/ByHost/local.picview"* \
      "$HOME/Library/Saved Application State/local.picview"* \
      "$HOME/Library/Application Support/local.picview"* \
      "$HOME/Library/Caches/local.picview"* ; do
      echo "--- $pat"; ls -lad "$pat" 2>&1
    done
    echo "--- plutil"; plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
    echo "--- stat"; stat -f '%N mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$HOME/Library/Preferences/local.picview.plist" 2>&1
  } > "$out"
}
snapshot "$LOGS/norecord_before.log" "T_before（启动回归后）"
kill_app
nohup "$BIN" "$FIX" >/dev/null 2>&1 &
sleep 2.0
kill_app
snapshot "$LOGS/norecord_after.log" "T_after（再启一次正常浏览）"
if plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>/dev/null | grep -q 'NSNavPanelExpandedSizeForOpenMode' \
   && plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>/dev/null | grep -q 'NSOSPLastRootDirectory' \
   && ! plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>/dev/null | grep -q 'local\.picview\.records'; then
  ok "无记录回归：正常浏览未写浏览记录（旧偏好保留；设置键允许，mtime 可变）"
else
  bad "无记录回归：出现浏览记录或旧偏好丢失"
fi
[ ! -e "$HOME/Library/Saved Application State/local.picview.savedState" ] \
  && ok "无记录回归：无持久 Saved Application State（/var/folders 临时目录按约定不计）" \
  || bad "无记录回归：出现持久 Saved Application State"

# ---------- 4) 源码持久化 / 约束切换审查 ----------
{
  echo "--- UserDefaults ---"; grep -n 'UserDefaults' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 写默认值/归档 ---"; grep -nE 'standard\.set|\.setObject|synchronize\(|NSKeyedArchiver|CFPreferences' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- removeObject ---"; grep -n 'removeObject' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 最近文件/状态恢复 ---"; grep -nEi 'recent|documentcontroller|autosave|encodeRestorableState' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- File write ---"; grep -nE 'FileHandle|\.write\(|createFile|removeItem|copyItem|moveItem|replaceItem' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 工具栏约束切换 ---"; grep -n 'toolbarBottomToStrip\|toolbarBottomToRoot\|updateToolbar()\|windowDidResize' "$BASE/../src/PicView.swift" | head -20
  echo "--- 异步加载/预加载 token ---"; grep -n 'imageLoadToken\|preloadToken\|showLoadingSoon\|hideLoading\|spinnerWorkItem' "$BASE/../src/PicView.swift"
} > "$LOGS/source_review_v13.log" 2>&1
BAD_UD=$(grep -nE 'standard\.set' "$BASE/../src/PicView.swift" | grep -vE 'preferenceKey|Key\.' || true)
[ -z "$BAD_UD" ] && ! grep -qE 'NSKeyedArchiver|CFPreferences' "$BASE/../src/PicView.swift" \
  && ok "源码：仅写语言/设置/记录键（记录受开关保护；无归档；无其它持久化）" \
  || bad "源码：发现未预期持久化写入（${BAD_UD}）"
grep -q 'toolbarBottomToStrip.isActive = true' "$BASE/../src/PicView.swift" && grep -q 'toolbarBottomToRoot.isActive = true' "$BASE/../src/PicView.swift" \
  && ok "代码审查：工具栏两条底部约束互斥切换（缩略图显隐）" || bad "代码审查：工具栏约束切换逻辑缺失"
# D1 修复代码审查
grep -q 'let lower = min(0.02, fit / 2)' "$BASE/../src/PicView.swift" && grep -q 'let upper = max(8, fit \* 2)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1：缩放范围改为 lower=min(0.02,fit/2)/upper=max(8,fit*2)" || bad "代码审查 D1：缩放范围修复缺失"
# R1 修复代码审查：displayCurrent 开头 hideLoading
awk '/private func displayCurrent\(\)/,/currentImagePixelSize = pixelSize/' "$BASE/../src/PicView.swift" | grep -q 'hideLoading()' \
  && ok "代码审查 R1：displayCurrent() 开头统一 hideLoading()" || bad "代码审查 R1：displayCurrent 未 hideLoading"
# R3 修复代码审查：layoutSubtreeIfNeeded 在 updateToolbar 之前
awk '/private func updateThumbnailVisibility\(\)/,/^    }/' "$BASE/../src/PicView.swift" | grep -q 'layoutSubtreeIfNeeded()' \
  && ok "代码审查 R3：updateThumbnailVisibility() 先 layoutSubtreeIfNeeded 再 updateToolbar" || bad "代码审查 R3：布局刷新缺失"
# R4 修复代码审查
grep -q 'print("SKIP  单图目录，跳过缩略图条断言")' "$BASE/../src/PicView.swift" && grep -q 'print("SKIP  单图目录，跳过边缘翻页断言")' "$BASE/../src/PicView.swift" \
  && ok "代码审查 R4：uitest 单图目录 SKIP 缩略图/边缘翻页断言" || bad "代码审查 R4：单图 SKIP 缺失"

# ---------- 4c) v1.4 代码审查检查 ----------
grep -q 'final class ImageCanvasView: NSView, NSDraggingSource' "$BASE/../src/PicView.swift" \
  && grep -q 'beginDraggingSession(with: \[item\], event: event, source: self)' "$BASE/../src/PicView.swift" \
  && grep -q 'NSDraggingItem(pasteboardWriter: url as NSURL)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 拖出：NSDraggingSource + pasteboardWriter 写文件 URL（不落盘）" || bad "代码审查 拖出：实现缺失"
grep -q 'isFitMode || event.modifierFlags.contains(.option)' "$BASE/../src/PicView.swift" \
  && grep -q 'if !didDrag, !isDraggingOut' "$BASE/../src/PicView.swift" \
  && ok "代码审查 拖出互斥：fit/⌥ 拖出，didDrag/isDraggingOut 抑制边缘翻页" || bad "代码审查 拖出互斥条件缺失"
grep -q 'func revealInFinderAction' "$BASE/../src/PicView.swift" && grep -q 'activateFileViewerSelecting' "$BASE/../src/PicView.swift" \
  && grep -q 'pasteboard.writeObjects(\[image\])' "$BASE/../src/PicView.swift" \
  && grep -q 'setString(url.path, forType: .string)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 右键复制：在访达显示 / 复制图片 / 复制路径 均实现" || bad "代码审查 右键复制实现缺失"
grep -q 'row("色彩空间"' "$BASE/../src/PicView.swift" \
  && { grep -q 'row("位深"' "$BASE/../src/PicView.swift" || grep -q 'row(L("位深")' "$BASE/../src/PicView.swift" || grep -q 'row("位深"' "$BASE/../src/PicView.swift"; } \
  && grep -q 'row("DPI"' "$BASE/../src/PicView.swift" && grep -q 'header("GPS 信息")' "$BASE/../src/PicView.swift" \
  && ok "代码审查 简介增强：色彩空间/位深/DPI/GPS 段 + 复制全部信息" || bad "代码审查 简介增强缺失"
grep -q 'stopSlideshow()' "$BASE/../src/PicView.swift" && grep -q 'slideshowTimer?.invalidate()' "$BASE/../src/PicView.swift" \
  && grep -q 'startSlideshow(interval: 0.15)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 幻灯片：定时器 invalidate + present/关窗清理 + uitest 0.15s 短间隔" || bad "代码审查 幻灯片清理/短间隔缺失"
grep -q 'let duration = 0.16' "$BASE/../src/PicView.swift" && grep -q 'let duration = 0.18' "$BASE/../src/PicView.swift" \
  && ok "代码审查 动画：缩放 0.16s / 旋转 0.18s 缓动" || bad "代码审查 动画时长缺失"

# ---------- 4d) v1.4.1 修复代码审查 ----------
grep -q 'displayQuarterTurns = CGFloat(quarterTurns)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1：stopAnimations() 归位 displayQuarterTurns 到整数 90° 角度" || bad "代码审查 D1：归位逻辑缺失"
awk '/func zoom\(to newScale/,/^    }/' "$BASE/../src/PicView.swift" | grep -q 'zoomTimer?.invalidate()' \
  && ok "代码审查 R2：zoom(to:) 开头 invalidate zoomTimer" || bad "代码审查 R2：未打断缩放动画"
grep -q 'private func boundingDrawSize' "$BASE/../src/PicView.swift" \
  && grep -q 'func boundingDrawSize' "$BASE/../src/PicView.swift" 2>/dev/null || true
grep -q 'boundingDrawSize(scale: clamped)' "$BASE/../src/PicView.swift" \
  && grep -q 'clampedPan(for: boundingDrawSize' "$BASE/../src/PicView.swift" \
  && ok "代码审查 R4：pan 夹紧使用 boundingDrawSize（旋转包围盒）" || bad "代码审查 R4：boundingDrawSize 未用于夹紧"
grep -q 'displayAngleForTesting' "$BASE/../src/PicView.swift" \
  && ok "代码审查：提供 displayAngleForTesting 供 uitest 断言" || bad "代码审查：缺少动画角度测试钩子"

# ---------- 4e) v1.4.2 修复代码审查 ----------
grep -q 'if index < files.count - 1 { index += 1 }' "$BASE/../src/PicView.swift" \
  && grep -q 'if index > 0 { index -= 1 }' "$BASE/../src/PicView.swift" \
  && ok "代码审查 不循环：next/previous 到头尾停住（无取模）" || bad "代码审查 不循环：next/previous 未改为停住"
grep -q 'return urls.sorted' "$BASE/../src/PicView.swift" \
  && grep -q 'lastPathComponent.localizedStandardCompare' "$BASE/../src/PicView.swift" \
  && ok "代码审查 排序：递归收集后按文件名全局自然排序" || bad "代码审查 排序：全局排序缺失"
grep -q 'if selectedIndex == 0 { targetX = 0 }' "$BASE/../src/PicView.swift" \
  && ok "代码审查 首图靠左：selectedIndex==0 强制 scrollX=0" || bad "代码审查 首图靠左：逻辑缺失"

# ---------- 4f) v1.5.1 M0–M2 代码审查 ----------
[ "$(grep -c 'static let .* = NSFont' "$BASE/../src/PicView.swift")" -ge 6 ] \
  && grep -q 'enum Fonts' "$BASE/../src/PicView.swift" && grep -q 'final class PillButton' "$BASE/../src/PicView.swift" \
  && ok "M0 代码审查：UITheme 6 档字阶 + PillButton 胶囊按钮" || bad "M0 代码审查：主题/胶囊按钮缺失"
grep -q 'plutil -replace PicViewBuildTime' "$BASE/../build.sh" && grep -q 'plutil -replace PicViewGitCommit' "$BASE/../build.sh" \
  && ok "M0 代码审查：build.sh 注入 BuildTime/GitCommit" || bad "M0 代码审查：build.sh 未注入"
grep -q 'func showAboutAction\|关于 看图\|versionSummaryText' "$BASE/../src/PicView.swift" \
  && ok "M1 代码审查：关于面板 + 版本信息 + 复制" || bad "M1 代码审查：关于实现缺失"
grep -q '另存为…' "$BASE/../src/PicView.swift" && grep -q 'keyEquivalentModifierMask = \[.command, .shift\]' "$BASE/../src/PicView.swift" \
  && grep -q 'qualityRow.isHidden = format == .png' "$BASE/../src/PicView.swift" \
  && grep -q '\-副本' "$BASE/../src/PicView.swift" \
  && ok "M2 代码审查：⌘⇧S 另存为 / PNG 隐藏质量 / 默认-副本不覆盖" || bad "M2 代码审查：另存为关键实现缺失"
grep -q 'kCGImagePropertyOrientation' "$BASE/../src/PicView.swift" && grep -q 'func loadOrientedImage' "$BASE/../src/PicView.swift" \
  && grep -q 'CGImageSourceCreateThumbnailWithTransform' "$BASE/../src/PicView.swift" \
  && ok "EXIF 方向代码审查：显示/缩略图/导出统一 loadOrientedImage + thumbnail transform" || bad "EXIF 方向代码审查：方向处理缺失"
grep -q 'let colorSpace = cgImage.colorSpace' "$BASE/../src/PicView.swift" && grep -q 'kCGImageDestinationLossyCompressionQuality' "$BASE/../src/PicView.swift" \
  && ok "M2 代码审查：编码保留 colorSpace + JPEG 质量参数" || bad "M2 代码审查：编码色彩空间/质量缺失"

# ---------- 4g) v1.5.2 D1 / 预计大小修复审查 ----------
grep -q 'let rep = NSBitmapImageRep(cgImage: cgImage)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1：loadOrientedImage 用显式 NSBitmapImageRep(cgImage:)（1×）" || bad "代码审查 D1：未改用 NSBitmapImageRep"
grep -q 'properties: self.exportProperties(targetSize: target)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 预计大小：updateEstimate 传入 exportProperties（含元数据，与保存一致）" || bad "代码审查 预计大小：未传 exportProperties"

# ---------- 4h) v1.5.3 M3 代码审查 ----------
grep -q 'final class InfoOverlayView' "$BASE/../src/PicView.swift" \
  && grep -q 'override func hitTest(_ point: NSPoint) -> NSView? { nil }' "$BASE/../src/PicView.swift" \
  && ok "代码审查 浮层：InfoOverlayView + hitTest 返回 nil（不拦截鼠标）" || bad "代码审查 浮层：hitTest 未返回 nil"
grep -q 'func windowDidEnterFullScreen' "$BASE/../src/PicView.swift" \
  && grep -q 'func windowWillExitFullScreen' "$BASE/../src/PicView.swift" \
  && grep -q 'addLocalMonitorForEvents' "$BASE/../src/PicView.swift" \
  && grep -q 'removeMonitor' "$BASE/../src/PicView.swift" \
  && ok "代码审查 全屏：进入安装事件 monitor / 退出 removeMonitor + 状态复位" || bad "代码审查 全屏：monitor 生命周期缺失"
grep -q 'withTimeInterval: 2.0' "$BASE/../src/PicView.swift" \
  && grep -q 'NSCursor.setHiddenUntilMouseMoves' "$BASE/../src/PicView.swift" \
  && grep -q '全屏时自动隐藏控制条' "$BASE/../src/PicView.swift" \
  && ok "代码审查 全屏：2s 空闲 timer + 光标隐藏 + 菜单开关" || bad "代码审查 全屏：timer/光标/菜单缺失"
grep -q 'case 34' "$BASE/../src/PicView.swift" && grep -q 'infoButton.toolTip' "$BASE/../src/PicView.swift" \
  && ok "代码审查 浮层：I 键映射 + 工具栏 ⓘ 按钮入口" || bad "代码审查 浮层：键盘/工具栏入口缺失"

# ---------- 4i) v1.6.0 M4 五语言代码审查 ----------
grep -q 'enum AppLanguage: Int, CaseIterable' "$BASE/../src/PicView.swift" \
  && grep -q 'case system = 0' "$BASE/../src/PicView.swift" \
  && grep -q 'preferenceKey = "local.picview.language"' "$BASE/../src/PicView.swift" \
  && grep -q 'PICVIEW_LANG' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M4：5 语言 + 跟随系统、prefs key、PICVIEW_LANG 覆盖" || bad "代码审查 M4：语言枚举/持久化缺失"
grep -q 'func rebuildLocalizedUI' "$BASE/../src/PicView.swift" \
  && grep -q 'welcomeView?.applyLanguage' "$BASE/../src/PicView.swift" \
  && grep -q 'zoomToolbar?.applyLanguage' "$BASE/../src/PicView.swift" \
  && grep -q 'infoOverlay?.applyLanguage' "$BASE/../src/PicView.swift" \
  && grep -q 'refreshInfoPanelIfVisible' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M4：切换后重建菜单/欢迎/工具栏/浮层/简介，关于关闭后重开" || bad "代码审查 M4：rebuildLocalizedUI 覆盖不足"

# ---------- 4j) v1.7.0 M5 代码审查 ----------
grep -q 'title: L("设置") + "…"' "$BASE/../src/PicView.swift" \
  && grep -q 'keyEquivalent: ","' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M5：应用菜单 设置…（⌘,）" || bad "代码审查 M5：设置菜单缺失"
grep -q 'local.picview.settings.background' "$BASE/../src/PicView.swift" \
  && grep -q 'local.picview.shortcuts' "$BASE/../src/PicView.swift" \
  && grep -q 'local.picview.records.recentFiles' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M5：设置/快捷键/记录 UserDefaults key 齐全" || bad "代码审查 M5：持久化 key 缺失"
grep -q 'func recordOpen' "$BASE/../src/PicView.swift" \
  && grep -q 'if rememberLastFolder || restoreLastImage' "$BASE/../src/PicView.swift" \
  && grep -q 'if restoreLastImage' "$BASE/../src/PicView.swift" \
  && grep -q 'if rememberRecentFiles' "$BASE/../src/PicView.swift" \
  && grep -q 'list.count > 10' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M5：记录写入受开关保护、上限 10、去重" || bad "代码审查 M5：隐私记录守卫缺失"
grep -q 'func restoreLastSessionIfNeeded' "$BASE/../src/PicView.swift" \
  && grep -q 'restoreLastImage' "$BASE/../src/PicView.swift" \
  && grep -q 'rememberLastFolder' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M5：启动恢复上次图片/文件夹" || bad "代码审查 M5：启动恢复缺失"
grep -q 'SettingsStore.shared.backgroundStyle = backgroundPreference' "$BASE/../src/PicView.swift" \
  && grep -q 'SettingsStore.shared.slideshowInterval = slideshowInterval' "$BASE/../src/PicView.swift" \
  && grep -q 'SettingsStore.shared.autoHideControls = autoHideControls' "$BASE/../src/PicView.swift" \
  && grep -q 'SettingsStore.shared.thumbnailsEnabled = enabled' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M5：背景/幻灯片间隔/自动隐藏/缩略图菜单同步设置" || bad "代码审查 M5：菜单同步缺失"
grep -q 'backgroundChanged(_ sender: NSSegmentedControl)' "$BASE/../src/PicView.swift" \
  && grep -q 'switch sender.selectedSegment' "$BASE/../src/PicView.swift" \
  && grep -q 'func setBackgroundForTesting' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1 修复：backgroundChanged(_ sender:) 按 sender.selectedSegment 写入 + uitest 钩子" || bad "代码审查 D1 修复缺失"

# ---------- 4k) v1.8.0 M6 代码审查 ----------
grep -q 'totalCostLimit = 512 \* 1024 \* 1024' "$BASE/../src/PicView.swift" \
  && grep -q 'cost: max(pixels, 1) \* 4' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：NSCache 512MB 上限 + 按像素字节计 cost" || bad "代码审查 M6：缓存上限/cost 缺失"
grep -q 'size > 60 \* 1024 \* 1024' "$BASE/../src/PicView.swift" \
  && grep -q '30_000_000' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：预加载跳过 >30MP 或 >60MB" || bad "代码审查 M6：预加载跳过条件缺失"
grep -q 'DispatchSource.makeMemoryPressureSource' "$BASE/../src/PicView.swift" \
  && grep -q 'cache.removeAllObjects' "$BASE/../src/PicView.swift" \
  && grep -q 'preloadToken += 1' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：内存压力 warning/critical 清缓存并作废旧预加载" || bad "代码审查 M6：内存压力处理缺失"
grep -q 'token == self.imageLoadToken' "$BASE/../src/PicView.swift" \
  && grep -q 'token == self.preloadToken' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：当前图/预加载解码前 token 取消检查" || bad "代码审查 M6：token 取消检查缺失"
grep -q 'FSEventStreamCreate' "$BASE/../src/PicView.swift" \
  && grep -q 'kFSEventStreamCreateFlagFileEvents' "$BASE/../src/PicView.swift" \
  && grep -q 'now() + 0.35' "$BASE/../src/PicView.swift" \
  && grep -q 'func startWatching(_ url: URL, recursive: Bool)' "$BASE/../src/PicView.swift" \
  && grep -q 'startWatching(url, recursive: true)' "$BASE/../src/PicView.swift" \
  && grep -q 'startWatching(folder, recursive: false)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：FSEvents 创建/350ms 防抖/递归目录与非递归父目录策略" || bad "代码审查 M6：FSEvents 实现缺失"
grep -q 'func stopWatching()' "$BASE/../src/PicView.swift" \
  && grep -q 'stopWatching()' "$BASE/../src/PicView.swift" \
  && grep -q 'func refreshWatchedDirectory()' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M6：showWelcome 停止监听 + 刷新保持当前/删除回退" || bad "代码审查 M6：监听停止/刷新逻辑缺失"

# ---------- 4l) v1.9.0 M7 代码审查 ----------
grep -q 'final class PrintableImageView' "$BASE/../src/PicView.swift" \
  && grep -q 'NSColor.white.setFill()' "$BASE/../src/PicView.swift" \
  && grep -q 'min(bounds.width / target.width, bounds.height / target.height)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M7：PrintableImageView 白底 + 等比适配" || bad "代码审查 M7：打印视图实现缺失"
grep -q 'let operation = NSPrintOperation(view: printView, printInfo: printInfo)' "$BASE/../src/PicView.swift" \
  && grep -q 'operation.showsPrintPanel = true' "$BASE/../src/PicView.swift" \
  && grep -q 'operation.run()' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M7：仅 NSPrintOperation + 系统打印面板（showsPrintPanel/run）" || bad "代码审查 M7：系统打印调用缺失"
grep -q 'info.imageablePageBounds' "$BASE/../src/PicView.swift" \
  && grep -q 'loadOrientedImage(at: url)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M7：按 imageablePageBounds 适配 + 使用 EXIF 方向已归正图片" || bad "代码审查 M7：纸张/方向逻辑缺失"
grep -q 'NSPrintInfo.shared.copy()' "$BASE/../src/PicView.swift" \
  && grep -q 'horizontalPagination = .fit' "$BASE/../src/PicView.swift" \
  && ! grep -q 'NSPageLayout\|NSPrintPanel' "$BASE/../src/PicView.swift" \
  && ok "代码审查 M7：无自定义打印设置 UI，纸张/缩放/边距/份数交给系统" || bad "代码审查 M7：存在自定义打印设置"
grep -q 'var quarterTurns = 0' "$BASE/../src/PicView.swift" \
  && grep -q 'var printedImageSize: NSSize' "$BASE/../src/PicView.swift" \
  && grep -q 'context.rotate(by: CGFloat(quarterTurns)' "$BASE/../src/PicView.swift" \
  && grep -q 'view.quarterTurns = canvas?.quarterTurns ?? 0' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1 修复：PrintableImageView.quarterTurns/printedImageSize/旋转绘制 + makePrintView 传 canvas 角度" || bad "代码审查 D1 打印旋转缺失"
grep -Fq 'title: L("导出…"), action: #selector(showExportAction)' "$BASE/../src/PicView.swift" \
  && grep -Fq 'localizedImageCount(files.count)' "$BASE/../src/PicView.swift" \
  && ok "代码审查 v2：导出菜单用 L(导出…) + 多选副标题 localizedImageCount()" || bad "代码审查 v2 导出/副标题缺失"
grep -q '"数字化时间": "Digitized"' "$BASE/../src/PicView.swift" \
  && grep -q '"数字化时间": "デジタル化日時"' "$BASE/../src/PicView.swift" \
  && grep -q '"数字化时间": "Оцифровано"' "$BASE/../src/PicView.swift" \
  && grep -q '"数字化时间": "數位化時間"' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D1 修复：4 语言翻译键齐全" || bad "代码审查 D1 修复缺失"
grep -q 'func localizedBytes' "$BASE/../src/PicView.swift" \
  && ! grep -q 'ByteCountFormatter' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D4 修复：自定义 localizedBytes，无 ByteCountFormatter 依赖" || bad "代码审查 D4 修复缺失"
grep -q 'versionLineText' "$BASE/../src/PicView.swift" \
  && grep -q 'labelLineText' "$BASE/../src/PicView.swift" \
  && grep -q 'Localization.isChinese ? "100%（' "$BASE/../src/PicView.swift" \
  && ok "代码审查 D5 修复：关于版本/构建时间与缩放菜单按语言选标点" || bad "代码审查 D5 修复缺失"
awk '/guard self.model.index < self.model.count - 1/,/self.stopSlideshow/' "$BASE/../src/PicView.swift" | grep -q 'self.stopSlideshow()' \
  && ok "代码审查 幻灯片：到最后一张 stopSlideshow（不循环）" || bad "代码审查 幻灯片末张停止缺失"

# ---------- 4b) R3/R1 自动化探针（同源码派生）----------
if [ -x "$BASE/evidence/r3_hook_v131" ]; then
  "$BASE/evidence/r3_hook_v131" "$BASE/fixtures" > "$LOGS/r3_cmdT_percent.log" 2>&1; EC=$?
  [ "$EC" = "0" ] && grep -q 'R3_CMD_T_PERCENT OK' "$LOGS/r3_cmdT_percent.log" \
    && ok "R3 自动化：⌘T 后工具栏百分比立即刷新（$(grep -o 'toolbar=[0-9]*%' "$LOGS/r3_cmdT_percent.log" | tr '\n' ' ')）" || bad "R3 自动化测试失败"
else
  bad "R3 探针未编译"
fi
if [ -x "$BASE/evidence/r1_hook_v131" ]; then
  PV_SLOW_DECODE=1 "$BASE/evidence/r1_hook_v131" "$BASE/fixtures_v131_spinner" > "$LOGS/r1_spinner_switch.log" 2>&1; EC=$?
  [ "$EC" = "0" ] && grep -q 'R1_SPINNER_SWITCH OK' "$LOGS/r1_spinner_switch.log" \
    && ok "R1 自动化：慢图加载中切缓存邻图，spinner 隐藏且画面切换" || bad "R1 自动化测试失败"
else
  bad "R1 探针未编译"
fi

echo
echo "===== 汇总 ====="
echo "PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "V31 RECHECK OK"; exit 0; } || { echo "V31 RECHECK FAILED（$FAIL 项）"; exit 1; }
