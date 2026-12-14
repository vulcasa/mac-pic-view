#!/bin/bash
# PicView 修复版增量复验（task-2）
# 只读 dist 的 app / 源码；只写 验证/logs/recheck/
# 覆盖：新构建身份、--scan/--selftest/--keytest 回归、keytest 空目录/不存在路径 watchdog、
#      直接二进制启动回归、无记录无回归、修复 2 分支代码审查。
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$BASE/../dist/PicView.app"
BIN="$BUNDLE/Contents/MacOS/PicView"
FIX="$BASE/fixtures"
LOGS="$BASE/logs/recheck"
LOCKED="$FIX/L1 一层/无权限 000"
PROBE="$BASE/evidence/windowprobe"
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
mkdir -p "$LOGS"

PASS=0; FAIL=0
ok()  { echo "PASS  $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL  $1"; FAIL=$((FAIL + 1)); }
procs() { pgrep -fl "$PAT" 2>/dev/null | grep -v 'bash -c' || true; }
kill_app() { pkill -f "$PAT" 2>/dev/null; sleep 0.8; pkill -f "$PAT" 2>/dev/null; sleep 0.4; }

echo "===== PicView 修复版复验 $(date '+%Y-%m-%d %H:%M:%S') ====="

# ---------- 1. 新构建身份 ----------
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "md5=$(md5 -q "$BIN")"
  stat -f 'binary size=%z mtime=%Sm' -t '%Y-%m-%d %H:%M:%S' "$BIN"
  echo "--- LC_BUILD_VERSION ---"
  otool -l "$BIN" | grep -A5 'LC_BUILD_VERSION'
  echo "--- Info.plist LSMinimumSystemVersion ---"
  plutil -extract LSMinimumSystemVersion raw -o - "$BUNDLE/Contents/Info.plist" 2>&1
  echo "--- codesign -dv ---"
  codesign -dv "$BUNDLE" 2>&1 | grep -E 'Identifier|Signature|CDHash|Format'
  echo "--- codesign --verify ---"
  codesign --verify --verbose=2 "$BUNDLE" 2>&1
  echo "nonstrict_exit=$?"
  echo "--- codesign --verify --strict ---"
  codesign --verify --strict --verbose=2 "$BUNDLE" 2>&1
  echo "strict_exit=$?"
} > "$LOGS/new_build_identity.log" 2>&1
NEW_MD5=$(grep -m1 '^md5=' "$LOGS/new_build_identity.log" | cut -d= -f2)
NEW_MINO=$(otool -l "$BIN" | awk '/minos /{print $2; exit}')
NEW_PLIST_MIN=$(plutil -extract LSMinimumSystemVersion raw -o - "$BUNDLE/Contents/Info.plist" 2>/dev/null)
[ "$NEW_MD5" = "164aebecaa2954482f3e422b1dfa811e" ] && ok "新构建二进制 md5=164aebec…（实际 ${NEW_MD5}）" || bad "新构建 md5 不符（实际 ${NEW_MD5}）"
[ "$NEW_MINO" = "13.0" ] && ok "二进制 minos=13.0（实际 ${NEW_MINO}）" || bad "二进制 minos 不符（实际 ${NEW_MINO}）"
[ "$NEW_PLIST_MIN" = "13.0" ] && ok "Info.plist LSMinimumSystemVersion=13.0" || bad "Info.plist min 版本不符（实际 ${NEW_PLIST_MIN}）"
grep -q 'nonstrict_exit=0' "$LOGS/new_build_identity.log" && ok "codesign --verify 非 strict exit 0" || bad "codesign 非 strict 校验失败"

# ---------- 2. 修复 2 代码审查（只读） ----------
{
  echo "--- chooseFolder() 取消分支（修复 2）---"
  sed -n '410,424p' "$BASE/../src/PicView.swift"
  echo "--- runKeyTest() 预检（修复 1）---"
  sed -n '437,456p' "$BASE/../src/PicView.swift"
  echo "--- build.sh 编译 target（修复 3）---"
  grep -n 'target' "$BASE/../build.sh"
  echo "--- Info.plist ---"
  grep -n -A1 'LSMinimumSystemVersion' "$BASE/../Info.plist"
} > "$LOGS/source_review_fixes.log" 2>&1
grep -q 'if !model.isLoaded { NSApp.terminate(nil) }' "$BASE/../src/PicView.swift" \
  && ok "修复 2 分支存在：取消时仅在 !model.isLoaded 时 terminate" \
  || bad "修复 2 分支未找到"
grep -q '目录不存在或没有图片' "$BASE/../src/PicView.swift" \
  && ok "修复 1 预检存在：目录/图片预检 FAIL 输出" \
  || bad "修复 1 预检未找到"

# ---------- 3. 回归：--scan / --selftest / --keytest（有效 fixture） ----------
chmod 000 "$LOCKED" 2>/dev/null || true
MODE=$(stat -f '%Sp' "$LOCKED")
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --scan %s\n' "$BIN" "$FIX"
  echo "locked_mode=$MODE"
} > "$LOGS/regression_scan.log"
"$BIN" --scan "$FIX" >> "$LOGS/regression_scan.log" 2>&1
SCAN_EC=$?
echo "exit=$SCAN_EC" >> "$LOGS/regression_scan.log"
SCAN_COUNT=$(grep -m1 '^count=' "$LOGS/regression_scan.log" | cut -d= -f2)
[ "$SCAN_EC" = "0" ] && [ "$SCAN_COUNT" = "14" ] && ok "回归 --scan：count=14 exit=0（locked_mode=${MODE}）" \
  || bad "回归 --scan：count=$SCAN_COUNT exit=$SCAN_EC"

chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --selftest %s\n' "$BIN" "$FIX"
} > "$LOGS/regression_selftest.log"
"$BIN" --selftest "$FIX" >> "$LOGS/regression_selftest.log" 2>&1
SELF_EC=$?
echo "exit=$SELF_EC" >> "$LOGS/regression_selftest.log"
SELF_PASS=$(grep -c '^PASS' "$LOGS/regression_selftest.log")
SELF_FAIL=$(grep -c '^FAIL' "$LOGS/regression_selftest.log")
[ "$SELF_EC" = "0" ] && [ "$SELF_FAIL" = "0" ] && grep -q 'SELFTEST OK' "$LOGS/regression_selftest.log" \
  && ok "回归 --selftest：$SELF_PASS PASS / 0 FAIL / SELFTEST OK / exit=0" \
  || bad "回归 --selftest：PASS=$SELF_PASS FAIL=$SELF_FAIL exit=$SELF_EC"

chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --keytest %s\n' "$BIN" "$FIX"
} > "$LOGS/regression_keytest.log"
"$BIN" --keytest "$FIX" >> "$LOGS/regression_keytest.log" 2>&1
KEY_EC=$?
echo "exit=$KEY_EC" >> "$LOGS/regression_keytest.log"
KEY_PASS=$(grep -c '^PASS' "$LOGS/regression_keytest.log")
KEY_FAIL=$(grep -c '^FAIL' "$LOGS/regression_keytest.log")
[ "$KEY_EC" = "0" ] && [ "$KEY_FAIL" = "0" ] && grep -q 'KEYTEST OK' "$LOGS/regression_keytest.log" \
  && ok "回归 --keytest：$KEY_PASS PASS / 0 FAIL / KEYTEST OK / exit=0" \
  || bad "回归 --keytest：PASS=$KEY_PASS FAIL=$KEY_FAIL exit=$KEY_EC"
chmod 755 "$LOCKED" 2>/dev/null || true   # 恢复权限

# ---------- 4. watchdog：keytest 空目录 / 不存在路径（要求 ≤2s、rc=1、无残留） ----------
watchdog_keytest() { # $1=label $2=path  → 输出 "rc elapsed"
  local label="$1" path="$2" log="$LOGS/watchdog_$1.log"
  local start end elapsed rc pid
  start=$(python3 -c 'import time;print(f"{time.time():.3f}")')
  {
    date '+date=%Y-%m-%d %H:%M:%S'
    printf 'cmd: %s --keytest %s\n' "$BIN" "$path"
    echo "watchdog: 后台运行 → sleep 6 → kill -0 检查"
  } > "$log"
  "$BIN" --keytest "$path" >> "$log" 2>&1 &
  pid=$!
  # watchdog：最多等 6s（等价 sleep 6 上限），期间每 20ms 用 kill -0 轮询以便测出真实退出耗时
  while kill -0 "$pid" 2>/dev/null; do
    now=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    over=$(python3 -c "print('yes' if ($now-$start) >= 6.0 else 'no')")
    if [ "$over" = "yes" ]; then break; fi
    sleep 0.02
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "verdict=HANG（watchdog 6s 上限内仍存活，已 kill -9）" >> "$log"
    echo "HANG 6.00"
  else
    wait "$pid"; rc=$?
    end=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    elapsed=$(python3 -c "print(f'{$end-$start:.2f}')")
    kill -0 "$pid" 2>/dev/null && still="yes" || still="no"
    echo "verdict=EXIT rc=$rc elapsed_s=${elapsed}（检测到时已退出；kill -0 复核存活=${still}）" >> "$log"
    echo "$rc $elapsed"
  fi
}

for case in "empty:$BASE/fixtures_empty" "nonexistent:/nonexistent/picview/dir"; do
  label="${case%%:*}"; path="${case#*:}"
  read -r wd_rc wd_elapsed <<< "$(watchdog_keytest "$label" "$path")"
  grep -q 'FAIL  目录不存在或没有图片' "$LOGS/watchdog_$label.log" \
    && fail_msg="含 FAIL 提示" || fail_msg="缺 FAIL 提示"
  if [ "$wd_rc" = "1" ] && python3 -c "exit(0 if float('$wd_elapsed') <= 2.0 else 1)" && [ "$fail_msg" = "含 FAIL 提示" ]; then
    ok "watchdog --keytest ${label}：exit=1、${wd_elapsed}s ≤ 2s、$fail_msg"
  else
    bad "watchdog --keytest ${label}：rc=$wd_rc elapsed=${wd_elapsed}s $fail_msg"
  fi
done
RESIDUAL=$(procs)
[ -z "$RESIDUAL" ] && ok "watchdog 后无残留 PicView 进程" || bad "watchdog 后有残留进程：$RESIDUAL"

# 附加观察（非必需）：单文件路径现在也被预检拒绝
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --keytest %s/IMG_2.JPG\n' "$BIN" "$FIX"
} > "$LOGS/watchdog_singlefile.log"
"$BIN" --keytest "$FIX/IMG_2.JPG" >> "$LOGS/watchdog_singlefile.log" 2>&1
echo "exit=$?" >> "$LOGS/watchdog_singlefile.log"

# ---------- 5. 启动回归：直接二进制启动（存活 >3s、无 crash log） ----------
kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s %s\n' "$BIN" "$FIX"
  echo "crash_before=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
} > "$LOGS/gui_direct.log"
nohup "$BIN" "$FIX" >> "$LOGS/gui_direct.log" 2>&1 &
sleep 2
P1=$(procs)
"$PROBE" >> "$LOGS/gui_direct.log" 2>&1 || true
sleep 1.5
P2=$(procs)
{
  echo "proc_at_2s=$P1"
  echo "proc_at_3.5s=$P2"
  echo "alive_ge_3s=$([ -n "$P1" ] && [ -n "$P2" ] && echo yes || echo no)"
  echo "crash_after=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
} >> "$LOGS/gui_direct.log"
[ -n "$P1" ] && [ -n "$P2" ] && ok "启动回归：进程存活 >3s（pid $(echo "$P1" | awk '{print $1}')）" || bad "启动回归：进程未存活 >3s"
grep -q 'owner=看图' "$LOGS/gui_direct.log" && grep -q '1200x828' "$LOGS/gui_direct.log" \
  && ok "启动回归：窗口探针见到 1200x828 主窗口（owner=看图）" || bad "启动回归：窗口探针未见到主窗口"
[ "$(grep '^crash_after=' "$LOGS/gui_direct.log" | cut -d= -f2)" = "0" ] && ok "启动回归：crash log=0" || bad "启动回归：出现 crash log"
kill_app
[ -z "$(procs)" ] && ok "pkill 收尾：无残留进程" || bad "pkill 收尾：仍有残留进程"

# ---------- 6. 无记录无回归（不弹选择框的启动路径不应新增偏好键） ----------
{
  echo "--- T_before ---"
  plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
  stat -f 'mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$HOME/Library/Preferences/local.picview.plist" 2>&1
} > "$LOGS/norecord_before.log"
kill_app
nohup "$BIN" "$FIX" >/dev/null 2>&1 &
sleep 2
kill_app
{
  echo "--- T_after ---"
  plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
  stat -f 'mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$HOME/Library/Preferences/local.picview.plist" 2>&1
  echo "--- Saved State / App Support / Caches ---"
  ls -d "$HOME/Library/Saved Application State/local.picview"* 2>&1 || true
  ls -d "$HOME/Library/Application Support/local.picview"* 2>&1 || true
  ls -d "$HOME/Library/Caches/local.picview"* 2>&1 || true
} > "$LOGS/norecord_after.log"
diff <(grep -vE '^(---|ls:)' "$LOGS/norecord_before.log") <(grep -vE '^(---|ls:)' "$LOGS/norecord_after.log") >/dev/null 2>&1 \
  && ok "无记录无回归：偏好内容与 mtime 未变（仍仅面板尺寸键，无路径记录）" \
  || bad "无记录无回归：偏好内容/mtime 发生变化，见 logs/recheck/norecord_*.log"

# ---------- 7. 汇总 ----------
echo
echo "===== 复验汇总 ====="
echo "PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -eq 0 ]; then
  echo "FIX RECHECK OK"
  exit 0
else
  echo "FIX RECHECK FAILED（$FAIL 项）"
  exit 1
fi
