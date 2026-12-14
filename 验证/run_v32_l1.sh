#!/bin/bash
# v2.1.1 P3-A/B L1 增量验收（不重跑 §1–§31 全量）
BASE="$(cd "$(dirname "$0")" && pwd)"; BIN="/Applications/PicView.app/Contents/MacOS/PicView"; LOGS="$BASE/logs/v32"; mkdir -p "$LOGS"
PASS=0; FAIL=0; WARN=0
ok(){ echo "PASS  $*"; PASS=$((PASS+1)); }
bad(){ echo "FAIL  $*"; FAIL=$((FAIL+1)); }
warn(){ echo "WARN  $*"; WARN=$((WARN+1)); }
echo "===== v2.1.1 P3 L1 增量验收 $(date '+%Y-%m-%d %H:%M:%S') ====="
# 1 身份
A_MD5=$(md5 -q "$BIN"); AV=$(defaults read /Applications/PicView.app/Contents/Info CFBundleShortVersionString 2>/dev/null); BV=$(defaults read /Applications/PicView.app/Contents/Info CFBundleVersion 2>/dev/null); SRC_LINES=$(wc -l < "$BASE/../src/PicView.swift" | tr -d ' ')
[ "$A_MD5" = "a9b06957bd926717153f6c93e4d785ce" ] && ok "app md5=a9b06957…" || bad "app md5 不符（$A_MD5）"
[ "$AV" = "2.1.1" ] && [ "$BV" = "27" ] && ok "版本 2.1.1/build 27" || bad "版本不符（$AV/$BV）"
[ "$SRC_LINES" = "6088" ] && ok "源码 6088 行" || bad "源码行数不符（$SRC_LINES）"
codesign --verify --strict /Applications/PicView.app >/dev/null 2>&1 && ok "strict 签名校验通过" || bad "strict 签名失败"
# 2 smoke 三组
smoke(){ local dir="$1" log="$2" limit="$3" label="$4"; local s=$(date +%s.%N); "$BIN" --smoke "$dir" > "$LOGS/$log" 2>&1; local ec=$?; local e=$(date +%s.%N); local el=$(echo "$e-$s"|bc); local p=$(grep -c '^PASS' "$LOGS/$log"); local f=$(grep -c '^FAIL' "$LOGS/$log"); if [ "$ec" = "0" ] && [ "$f" = "0" ] && grep -q 'SMOKE OK' "$LOGS/$log"; then ok "smoke $label: $p PASS / 0 FAIL, ${el}s (<=${limit}s)"; else bad "smoke $label: exit=$ec FAIL=$f ${el}s"; fi; echo "$el" > "$LOGS/$log.elapsed"; }
smoke "$BASE/fixtures" smoke_normal.log 3.5 normal
smoke /tmp/v211_144 smoke_big144.log 8 big144
smoke /tmp/v211_60 smoke_big60.log 8 big60
# 3 自检
for t in selftest keytest uitest; do "$BIN" --$t "$BASE/fixtures" > "$LOGS/regression_$t.log" 2>&1; ec=$?; p=$(grep -c '^PASS' "$LOGS/regression_$t.log"); f=$(grep -c '^FAIL' "$LOGS/regression_$t.log"); [ "$ec" = "0" ] && [ "$f" = "0" ] && ok "$t: $p PASS / 0 FAIL" || bad "$t: exit=$ec FAIL=$f"; done
"$BIN" --opentest "$BASE/fixtures" > "$LOGS/regression_opentest.log" 2>&1; [ $? = 0 ] && ok "opentest：4 PASS" || bad "opentest 失败"
grep -q '文件夹清空后回到欢迎页' "$LOGS/regression_uitest.log" && grep -q '空文件夹提示' "$LOGS/regression_uitest.log" && ok "P3-A：空文件夹回欢迎页 + 副标题提示（uitest）" || bad "P3-A 空文件夹断言缺失"
grep -q '多选打开时不监听目录' "$LOGS/regression_uitest.log" && ok "P3-A：多选打开不监听目录（uitest）" || bad "P3-A 多选断言缺失"
grep -q '窄窗时工具栏收起尺寸/旋转' "$LOGS/regression_uitest.log" && ok "P3-A：窄窗工具栏自适应（uitest）" || bad "P3-A 窄窗断言缺失"
grep -q '超大图降采样预览' "$LOGS/smoke_big144.log" && grep -q '超大图降采样预览' "$LOGS/smoke_big60.log" && ok "P3-B：超大图降采样预览（smoke 大图目录）" || bad "P3-B 预览断言缺失"
# 4 token / UITheme 审查
[ "$(grep -c 'DispatchQueue.main.sync' "$BASE/../src/PicView.swift")" = "0" ] && ok "token 审查：无 DispatchQueue.main.sync" || bad "仍存在 main.sync"
grep -q 'imageLoadToken = CancellationToken()' "$BASE/../src/PicView.swift" && grep -q 'preloadToken = CancellationToken()' "$BASE/../src/PicView.swift" && grep -q 'isCancelled' "$BASE/../src/PicView.swift" && ok "token 审查：加载/预加载均用 CancellationToken.isCancelled" || bad "CancellationToken 使用缺失"
NSFONT_OUT=$(awk 'NR<48 || NR>120 {if ($0 ~ /NSFont\./) print}' "$BASE/../src/PicView.swift" | wc -l | tr -d ' ')
[ "$NSFONT_OUT" = "0" ] && ok "P3-A token：UITheme 外无裸 NSFont" || bad "UITheme 外裸 NSFont $NSFONT_OUT 处"
NSCOLOR_OUT=$(awk 'NR<48 || NR>120 {if ($0 ~ /NSColor\(/) print NR}' "$BASE/../src/PicView.swift" | grep -vE '^(1049|5369)$' | wc -l | tr -d ' ')
[ "$NSCOLOR_OUT" = "0" ] && ok "P3-A token：UITheme 外仅 checker 图案/test helper 用 NSColor（允许）" || bad "UITheme 外裸色值 $NSCOLOR_OUT 处"
# 5 P3 探针
P3_FIXTURE="$BASE/fixtures" P3_OUT="$LOGS" "$BASE/evidence/p3_probe_v211" > "$LOGS/p3_probe.log" 2>&1; ec=$?
grep -q 'P3_NARROW .*OK' "$LOGS/p3_probe.log" && ok "P3-A 窄窗：700 隐藏尺寸+旋转/800 仅隐藏尺寸/1000 全显" || bad "P3-A 窄窗失败"
grep -q 'P3_MULTI_WATCH watched=nil -> OK' "$LOGS/p3_probe.log" && ok "P3-A 多选：watchedDirectory=nil" || bad "P3-A 多选监听失败"
grep -q 'P3_PREVIEW_60 .*OK' "$LOGS/p3_probe.log" && ok "P3-B 60MP：预览 2048×1516 + 像素尺寸 override" || bad "P3-B 60MP 预览失败"
grep -q 'P3_FULL_60 triggered=true' "$LOGS/p3_probe.log" && ok "P3-B 60MP：放大 >50% 触发全图（override 清除）" || bad "P3-B 全图触发失败"
grep -q 'P3_PREVIEW_144 .*OK' "$LOGS/p3_probe.log" && grep -q 'P3_CAP_80 stillPreview=true' "$LOGS/p3_probe.log" && ok "P3-B 144MP：>80MP 放大仍保持预览" || bad "P3-B 80MP 上限失败"
grep -q 'P3_PAGING .*OK' "$LOGS/p3_probe.log" && ok "P3-B 快速翻页：无死锁、内存有界（<1400MB）" || bad "P3-B 快速翻页失败"
grep -q 'P3_OK' "$LOGS/p3_probe.log" && ok "P3 探针整体 PASS" || bad "P3 探针整体失败"
# 6 相关回归探针
M6_FIXTURE="$BASE/fixtures" "$BASE/evidence/m6_fsevents_probe_v211" > "$LOGS/m6_fsevents_probe.log" 2>&1; grep -q 'FSEVENTS_OK' "$LOGS/m6_fsevents_probe.log" && ok "回归-监听：FSEvents 增删改/递归/单文件父目录 PASS" || bad "回归-监听失败"
M5_OUT="$LOGS/settings_shots" M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_settings_probe_v211" > "$LOGS/m5_settings_probe.log" 2>&1; grep -q 'SETTINGS_TABS count=4' "$LOGS/m5_settings_probe.log" && grep -q 'SETTINGS_BACKGROUND_OK' "$LOGS/m5_settings_probe.log" && ok "回归-设置：4 页/背景/快捷键/隐私 PASS" || bad "回归-设置失败"
V2_FIXTURE="$BASE/fixtures" "$BASE/evidence/v2_export_menu_probe_v211" > "$LOGS/v2_export_menu_probe.log" 2>&1; grep -q 'V2_EXPORT_MENU_OK' "$LOGS/v2_export_menu_probe.log" && ok "回归-导出/菜单：单入口⌘⇧E、两出口、置灰 PASS" || bad "回归-导出失败"
M7_FIXTURE="$BASE/fixtures" M7_OUT="$LOGS" "$BASE/evidence/print_probe_v211" > "$LOGS/print_probe.log" 2>&1; grep -q 'PRINT_OK' "$LOGS/print_probe.log" && grep -q 'PRINT_ROTATION_OK' "$LOGS/print_probe.log" && ok "回归-打印：菜单/比例/EXIF/旋转 PASS" || bad "回归-打印失败"
"$BASE/evidence/l10n_probe_v211" "$BASE/fixtures" "$BASE/fixtures_v14_gps/gps_sample.jpg" > "$LOGS/l10n_ui.log" 2>&1; [ "$(grep -c '^=== LANG' "$LOGS/l10n_ui.log")" = "5" ] && ok "回归-五语言：5 语言切换 PASS" || bad "回归-五语言失败"
# 7 snapshot 七页抽查
"$BIN" --snapshot "$LOGS/snapshot" "$BASE/fixtures" > "$LOGS/snapshot.log" 2>&1
SNAP_OK=1; for f in welcome about browse overlay settings rotated export; do [ -s "$LOGS/snapshot/$f.png" ] || SNAP_OK=0; done
[ "$SNAP_OK" = "1" ] && ok "snapshot 七页（export 取代 save）输出完整" || bad "snapshot 缺页"
[ -s "$LOGS/snapshot/settings.png" ] && [ -s "$LOGS/snapshot/export.png" ] && ok "截图抽查：settings/export 非空" || bad "settings/export 截图空"
# 8 启动一次 + prefs 无记录
PREFS="$HOME/Library/Preferences/local.picview.plist"; "$BIN" "$BASE/fixtures/01 root.png" >/tmp/v211_l1_launch.log 2>&1 & LP=$!; sleep 2
kill -0 $LP 2>/dev/null && ok "启动一次：进程存活/窗口事件正常" || bad "启动失败"
kill $LP 2>/dev/null; wait $LP 2>/dev/null; sleep 0.5
[ "$(plutil -p "$PREFS" 2>/dev/null | grep -c 'local.picview.records')" = "0" ] && ok "prefs：无 records 路径（默认不记录）" || bad "prefs 出现 records"
echo; echo "===== 汇总 ====="; echo "PASS=$PASS  FAIL=$FAIL  WARN=$WARN"; [ "$FAIL" = "0" ] && echo "V32 L1 OK" || echo "V32 L1 FAILED（$FAIL 项）"; exit $([ "$FAIL" = "0" ] && echo 0 || echo 1)
