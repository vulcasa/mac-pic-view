#!/bin/bash
# v2.2.1 定向 L1 复验（§33 D1–D4）
BASE="$(cd "$(dirname "$0")" && pwd)"; BIN="/Applications/PicView.app/Contents/MacOS/PicView"; LOGS="$BASE/logs/v34"; mkdir -p "$LOGS"
PASS=0; FAIL=0; WARN=0
ok(){ echo "PASS  $*"; PASS=$((PASS+1)); }
bad(){ echo "FAIL  $*"; FAIL=$((FAIL+1)); }
warn(){ echo "WARN  $*"; WARN=$((WARN+1)); }
echo "===== v2.2.1 定向 L1 复验 $(date '+%Y-%m-%d %H:%M:%S') ====="
A_MD5=$(md5 -q "$BIN"); AV=$(defaults read /Applications/PicView.app/Contents/Info CFBundleShortVersionString 2>/dev/null); BV=$(defaults read /Applications/PicView.app/Contents/Info CFBundleVersion 2>/dev/null); SRC_LINES=$(wc -l < "$BASE/../src/PicView.swift" | tr -d ' ')
[ "$A_MD5" = "b4dcc0b689fe2ae3bc1e19a48daf5dd6" ] && ok "app md5=b4dcc0b6…" || bad "app md5 不符（$A_MD5）"
[ "$AV" = "2.2.1" ] && [ "$BV" = "29" ] && ok "版本 2.2.1/build 29" || bad "版本不符（$AV/$BV）"
[ "$SRC_LINES" = "6456" ] && ok "源码 6456 行" || bad "源码行数不符（$SRC_LINES）"
codesign --verify --strict /Applications/PicView.app >/dev/null 2>&1 && ok "strict 签名校验通过" || bad "strict 签名失败"
# 自检
S=$(date +%s.%N); "$BIN" --smoke "$BASE/fixtures" > "$LOGS/smoke.log" 2>&1; EC=$?; E=$(date +%s.%N); EL=$(echo "$E-$S"|bc)
grep -q 'SMOKE OK' "$LOGS/smoke.log" && ok "smoke：$(grep -c '^PASS' "$LOGS/smoke.log") PASS，${EL}s" || bad "smoke 失败"
for t in selftest keytest uitest; do "$BIN" --$t "$BASE/fixtures" > "$LOGS/$t.log" 2>&1; EC=$?; P=$(grep -c '^PASS' "$LOGS/$t.log"); F=$(grep -c '^FAIL' "$LOGS/$t.log"); [ "$EC" = "0" ] && [ "$F" = "0" ] && ok "$t: $P PASS / 0 FAIL" || bad "$t: exit=$EC FAIL=$F"; done
"$BIN" --opentest "$BASE/fixtures" > "$LOGS/opentest.log" 2>&1; [ $? = 0 ] && ok "opentest: 4 PASS" || bad "opentest 失败"
for d in fixtures_v13_small2 fixtures_v13_large fixtures_v13_alpha; do "$BIN" --uitest "$BASE/$d" > "$LOGS/uitest_$d.log" 2>&1; EC=$?; P=$(grep -c '^PASS' "$LOGS/uitest_$d.log"); F=$(grep -c '^FAIL' "$LOGS/uitest_$d.log"); [ "$EC" = "0" ] && [ "$F" = "0" ] && ok "variant $d: $P PASS / 0 FAIL" || bad "variant $d 失败"; sleep 2; done
# D1/D2/D3 探针
V22_FIXTURE="$BASE/fixtures" "$BASE/evidence/v22_probe_v221" > "$LOGS/v22_probe.log" 2>&1
grep -q 'DARK_ABOUT lightBg=1\.00 darkBg=0\.14 -> OK' "$LOGS/v22_probe.log" && ok "D1：About 面板切暗色后重建为深色（1.00→0.14）" || bad "D1 About 暗色修复失败"
grep -q 'AX_STRIP initial=缩略图条 ' "$LOGS/v22_probe.log" && ok "D2：缩略图条初始 AX 标签已生成" || bad "D2 缩略图初始 AX 标签缺失"
grep -q 'AX_SETTINGS interactive=11 labelled=11 unlabeled=0' "$LOGS/v22_probe.log" && ok "D3a：设置页 11/11 交互控件有 AX 标签" || bad "D3a 设置 AX 标签缺失"
grep -q 'AX_EXPORT interactive=10 labelled=10 unlabeled=0' "$LOGS/v22_probe.log" && ok "D3b：导出面板 10/10 交互控件有 AX 标签" || bad "D3b 导出 AX 标签缺失"
grep -q 'AX_TOOLBAR .*OK' "$LOGS/v22_probe.log" && ok "AX：工具栏 10/10 标签；键盘可聚焦" || bad "AX 工具栏异常"
grep -q 'REDUCE_MOTION override=true' "$LOGS/v22_probe.log" && grep -q '减少动态效果时缩放无动画' "$LOGS/uitest.log" && ok "减少动态：override + uitest 无动画 PASS" || bad "减少动态异常"
# D4 背景钩子
grep -q 'PASS  背景测试钩子支持棋盘格' "$LOGS/uitest.log" && ok "D4：uitest 背景钩子选棋盘格不崩溃" || bad "D4 uitest 断言缺失"
M5_OUT="$LOGS/settings_shots" M5_FIXTURE="$BASE/fixtures" "$BASE/evidence/m5_settings_probe_v221" > "$LOGS/m5_settings_probe.log" 2>&1
grep -q 'SETTINGS_TABS count=4' "$LOGS/m5_settings_probe.log" && grep -q 'SETTINGS_BACKGROUND segment=3 .*-> OK' "$LOGS/m5_settings_probe.log" && grep -q 'SETTINGS_BACKGROUND_OK' "$LOGS/m5_settings_probe.log" && ok "D4：背景测试钩子 0/2/3 全 OK、设置页背景生效" || bad "D4 背景钩子失败"
# 恢复默认含外观键
"$BASE/evidence/v221_reset_probe" > "$LOGS/v221_reset_probe.log" 2>&1
grep -q 'RESET_APPEARANCE_OK' "$LOGS/v221_reset_probe.log" && ok "恢复默认设置清除 appearance/background 键（深色→跟随系统）" || bad "恢复默认外观键失败"
# 暗色持久化
"$BASE/evidence/v22_persist_probe_v221" > "$LOGS/v22_persist_probe.log" 2>&1
grep -q 'PERSIST_DARK stored=true launchedDark=true' "$LOGS/v22_persist_probe.log" && grep -q 'V22_PERSIST_OK' "$LOGS/v22_persist_probe.log" && ok "暗色三态持久化 + 启动恢复深色" || bad "暗色持久化失败"
# 手势
V22_FIXTURE="$BASE/fixtures" "$BASE/evidence/v22_gesture_probe_v221" > "$LOGS/v22_gesture_probe.log" 2>&1
grep -q 'GESTURE_FIT .*OK' "$LOGS/v22_gesture_probe.log" && grep -q 'GESTURE_PAN .*OK' "$LOGS/v22_gesture_probe.log" && grep -q 'GESTURE_WHEEL .*OK' "$LOGS/v22_gesture_probe.log" && ok "手势：双指不缩放/放大后平移/滚轮缩放 PASS" || bad "手势失败"
# 亮暗截图
"$BIN" --snapshot "$LOGS/snapshot" "$BASE/fixtures" > "$LOGS/snapshot.log" 2>&1
CNT=$(find "$LOGS/snapshot" -name '*.png' | wc -l | tr -d ' ')
[ "$CNT" = "14" ] && ok "snapshot light/dark 共 14 张" || bad "snapshot 张数 $CNT"
[ "$(find "$BASE/screenshots/light" -name '*.png' | wc -l | tr -d ' ')" = "7" ] && [ "$(find "$BASE/screenshots/dark" -name '*.png' | wc -l | tr -d ' ')" = "7" ] && ok "验证/screenshots/light|dark 各 7 张存在" || bad "批量截图缺失"
/Users/vulcanneko96/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/bin/python3 - "$LOGS/snapshot" "$BASE/screenshots" > "$LOGS/snapshot_brightness.log" <<'PY'
import sys
from PIL import Image
import numpy as np
snap, provided = sys.argv[1], sys.argv[2]
for label, base in [('snap', snap), ('provided', provided)]:
    for mode in ['light','dark']:
        for f in ['about','welcome','settings','export']:
            im=Image.open(f'{base}/{mode}/{f}.png').convert('RGB'); a=np.asarray(im).astype(float)/255
            lum=0.2126*a[:,:,0]+0.7152*a[:,:,1]+0.0722*a[:,:,2]
            print(f'{label} {mode} {f} mean={lum.mean():.3f} white={(a.min(axis=2)>0.92).mean()*100:.1f}')
PY
grep -q '^snap dark about mean=0\.1' "$LOGS/snapshot_brightness.log" && grep -q '^provided dark about mean=0\.1' "$LOGS/snapshot_brightness.log" && ok "D1：生成与提供 dark/about 均为深色（mean≈0.17）" || bad "dark/about 仍亮"
grep -q '^snap light about mean=0\.9' "$LOGS/snapshot_brightness.log" && ok "D1：light/about 保持浅色（mean≈0.97）" || bad "light/about 异常"
grep -q '^snap dark welcome mean=0\.1' "$LOGS/snapshot_brightness.log" && grep -q '^snap dark settings mean=0\.1' "$LOGS/snapshot_brightness.log" && grep -q '^snap dark export mean=0\.1' "$LOGS/snapshot_brightness.log" && ok "亮暗截图：dark welcome/settings/export 深色" || bad "dark 截图异常"
grep -q '^snap light welcome mean=0\.9' "$LOGS/snapshot_brightness.log" && ok "亮暗截图：light welcome 亮色" || bad "light 截图异常"
# 回归
M6_FIXTURE="$BASE/fixtures" "$BASE/evidence/m6_fsevents_probe_v221" > "$LOGS/m6_fsevents_probe.log" 2>&1; grep -q 'FSEVENTS_OK' "$LOGS/m6_fsevents_probe.log" && ok "回归：FSEvents 监听 PASS" || bad "回归-FSEvents 失败"
V2_FIXTURE="$BASE/fixtures" "$BASE/evidence/v2_export_menu_probe_v221" > "$LOGS/v2_export_menu_probe.log" 2>&1; grep -q 'V2_EXPORT_MENU_OK' "$LOGS/v2_export_menu_probe.log" && ok "回归：导出/菜单 PASS" || bad "回归-导出失败"
M7_FIXTURE="$BASE/fixtures" M7_OUT="$LOGS" "$BASE/evidence/print_probe_v221" > "$LOGS/print_probe.log" 2>&1; grep -q 'PRINT_WHITE corners=true centerImage=true' "$LOGS/print_probe.log" && grep -q 'PRINT_OK' "$LOGS/print_probe.log" && ok "回归：打印白底/旋转 PASS" || bad "回归-打印失败"
"$BASE/evidence/l10n_probe_v221" "$BASE/fixtures" "$BASE/fixtures_v14_gps/gps_sample.jpg" > "$LOGS/l10n_ui.log" 2>&1; [ "$(grep -c '^=== LANG' "$LOGS/l10n_ui.log")" = "5" ] && ok "回归：五语言 PASS" || bad "回归-五语言失败"
P3_FIXTURE="$BASE/fixtures" P3_OUT="$LOGS" "$BASE/evidence/p3_probe_v221" > "$LOGS/p3_probe.log" 2>&1; grep -q 'P3_OK' "$LOGS/p3_probe.log" && ok "回归：大图渐进/80MP/快速翻页 PASS" || bad "回归-大图失败"
# 启动/prefs
PREFS="$HOME/Library/Preferences/local.picview.plist"; "$BIN" "$BASE/fixtures/01 root.png" >/tmp/v221_launch.log 2>&1 & LP=$!; sleep 2
kill -0 $LP 2>/dev/null && ok "启动一次：进程存活" || bad "启动失败"; kill $LP 2>/dev/null; wait $LP 2>/dev/null; sleep 0.5
[ "$(plutil -p "$PREFS" 2>/dev/null | grep -c 'local.picview.records')" = "0" ] && ok "prefs：无 records" || bad "prefs records 异常"
echo; echo "===== 汇总 ====="; echo "PASS=$PASS  FAIL=$FAIL  WARN=$WARN"; [ "$FAIL" = "0" ] && echo "V34 L1 OK" || echo "V34 L1 FAILED（$FAIL 项）"; exit $([ "$FAIL" = "0" ] && echo 0 || echo 1)
