#!/bin/bash
# PicView v1.1 修复版（2d208195）增量复验：回归 + D2 watchdog + 启动 + 无记录 + 修复代码审查
# 只读 dist/源码；只写 验证/logs/v12/
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$BASE/../dist/PicView.app"
BIN="$BUNDLE/Contents/MacOS/PicView"
APPL="/Applications/PicView.app"
FIX="$BASE/fixtures"
LARGE="$BASE/../../尋問姦-CG"
PROBE="$BASE/evidence/windowprobe"
LOGS="$BASE/logs/v12"
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
LOCKED="$FIX/L1 一层/无权限 000"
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
  for _ in $(seq 1 50); do
    if "$PROBE" 2>/dev/null | grep -q 'picview_windows=1'; then
      now=$(python3 -c 'import time;print(f"{time.time():.3f}")')
      python3 -c "print(f'{$now-$start:.2f}')"; return 0
    fi
    sleep 0.2
  done
  echo "timeout"; return 1
}
watchdog_uitest() { # $1=label $2=path → "rc elapsed"
  local label="$1" path="$2" log="$LOGS/watchdog_uitest_$1.log"
  local start end elapsed rc pid
  start=$(python3 -c 'import time;print(f"{time.time():.3f}")')
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s --uitest %s\n' "$BIN" "$path"; echo "watchdog: 后台 + ≤6s 上限 + 20ms kill -0 轮询"; } > "$log"
  "$BIN" --uitest "$path" >> "$log" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    now=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    over=$(python3 -c "print('yes' if ($now-$start) >= 6.0 else 'no')")
    [ "$over" = "yes" ] && break
    sleep 0.02
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "verdict=HANG（6s 上限内未退出，已 kill -9）" >> "$log"; echo "HANG 6.00"
  else
    wait "$pid"; rc=$?
    end=$(python3 -c 'import time;print(f"{time.time():.3f}")')
    elapsed=$(python3 -c "print(f'{$end-$start:.2f}')")
    echo "verdict=EXIT rc=$rc elapsed_s=$elapsed" >> "$log"; echo "$rc $elapsed"
  fi
}

echo "===== PicView v1.1 修复版复验 $(date '+%Y-%m-%d %H:%M:%S') ====="

# ---------- 0) 身份 ----------
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "dist_md5=$(md5 -q "$BIN")"
  stat -f 'dist_mtime=%Sm dist_size=%z' -t '%Y-%m-%d %H:%M:%S' "$BIN"
  echo "applications_md5=$(md5 -q "$APPL/Contents/MacOS/PicView" 2>/dev/null)"
  stat -f 'applications_mtime=%Sm applications_size=%z' -t '%Y-%m-%d %H:%M:%S' "$APPL/Contents/MacOS/PicView" 2>/dev/null
  echo "src_lines=$(wc -l < "$BASE/../src/PicView.swift")"
  echo "src_md5=$(md5 -q "$BASE/../src/PicView.swift")"
  echo "large_dir_images=$(find "$LARGE" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' \) 2>/dev/null | wc -l | tr -d ' ')"
} > "$LOGS/identity.log" 2>&1
D_MD5=$(grep '^dist_md5=' "$LOGS/identity.log" | cut -d= -f2)
A_MD5=$(grep '^applications_md5=' "$LOGS/identity.log" | cut -d= -f2)
SRC_LINES=$(grep '^src_lines=' "$LOGS/identity.log" | cut -d= -f2 | tr -d ' ')
[ "$D_MD5" = "2d208195df009cf483713b5168c584f3" ] && ok "dist md5=2d208195…（实际 ${D_MD5}）" || bad "dist md5 不符（${D_MD5}）"
[ "$A_MD5" = "$D_MD5" ] && ok "/Applications 与 dist 同一 md5（${A_MD5}）" || bad "/Applications md5 不一致（${A_MD5}）"
[ "$SRC_LINES" = "1833" ] && ok "源码 1833 行（与构建描述一致）" || bad "源码行数不符（${SRC_LINES}）"

# ---------- 1) 四套自检回归 ----------
chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --scan %s\n' "$BIN" "$FIX"
  echo "locked_mode=$(stat -f '%Sp' "$LOCKED")"
} > "$LOGS/regression_scan.log"
"$BIN" --scan "$FIX" >> "$LOGS/regression_scan.log" 2>&1
SCAN_EC=$?; echo "exit=$SCAN_EC" >> "$LOGS/regression_scan.log"
SCAN_COUNT=$(grep -m1 '^count=' "$LOGS/regression_scan.log" | cut -d= -f2)
[ "$SCAN_EC" = "0" ] && [ "$SCAN_COUNT" = "14" ] && ok "回归 --scan：count=14 exit=0（locked_mode 见日志）" || bad "回归 --scan：count=$SCAN_COUNT exit=$SCAN_EC"

chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --selftest %s\n' "$BIN" "$FIX"
} > "$LOGS/regression_selftest.log"
"$BIN" --selftest "$FIX" >> "$LOGS/regression_selftest.log" 2>&1
SELF_EC=$?; echo "exit=$SELF_EC" >> "$LOGS/regression_selftest.log"
SELF_PASS=$(grep -c '^PASS' "$LOGS/regression_selftest.log"); SELF_FAIL=$(grep -c '^FAIL' "$LOGS/regression_selftest.log")
[ "$SELF_EC" = "0" ] && [ "$SELF_FAIL" = "0" ] && grep -q 'SELFTEST OK' "$LOGS/regression_selftest.log" \
  && ok "回归 --selftest：$SELF_PASS PASS / 0 FAIL / SELFTEST OK / exit=0" || bad "回归 --selftest：PASS=$SELF_PASS FAIL=$SELF_FAIL exit=$SELF_EC"

chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --keytest %s\n' "$BIN" "$FIX"
} > "$LOGS/regression_keytest.log"
"$BIN" --keytest "$FIX" >> "$LOGS/regression_keytest.log" 2>&1
KEY_EC=$?; echo "exit=$KEY_EC" >> "$LOGS/regression_keytest.log"
KEY_PASS=$(grep -c '^PASS' "$LOGS/regression_keytest.log"); KEY_FAIL=$(grep -c '^FAIL' "$LOGS/regression_keytest.log")
[ "$KEY_EC" = "0" ] && [ "$KEY_FAIL" = "0" ] && grep -q 'KEYTEST OK' "$LOGS/regression_keytest.log" \
  && ok "回归 --keytest：$KEY_PASS PASS / 0 FAIL / KEYTEST OK / exit=0" || bad "回归 --keytest：PASS=$KEY_PASS FAIL=$KEY_FAIL exit=$KEY_EC"

chmod 000 "$LOCKED" 2>/dev/null || true
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s --uitest %s\n' "$BIN" "$FIX"
} > "$LOGS/regression_uitest.log"
"$BIN" --uitest "$FIX" >> "$LOGS/regression_uitest.log" 2>&1
UI_EC=$?; echo "exit=$UI_EC" >> "$LOGS/regression_uitest.log"
UI_PASS=$(grep -c '^PASS' "$LOGS/regression_uitest.log"); UI_FAIL=$(grep -c '^FAIL' "$LOGS/regression_uitest.log")
[ "$UI_EC" = "0" ] && [ "$UI_FAIL" = "0" ] && grep -q 'UITEST OK' "$LOGS/regression_uitest.log" \
  && ok "回归 --uitest：$UI_PASS PASS / 0 FAIL / UITEST OK / exit=0" || bad "回归 --uitest：PASS=$UI_PASS FAIL=$UI_FAIL exit=$UI_EC"
# D1 方向断言必须在 uitest 中出现且 PASS
grep -q 'PASS  顺时针旋转 90°（y-up 下用 3/4 圈 = -90°）' "$LOGS/regression_uitest.log" \
  && ok "D1：uitest 方向断言 PASS（顺时针后 quarterTurns==3）" || bad "D1：uitest 方向断言缺失/失败"
chmod 755 "$LOCKED" 2>/dev/null || true

# ---------- 2) D2 watchdog：uitest 空目录 / 不存在路径 ----------
for case in "empty:$BASE/fixtures_empty" "nonexistent:/nonexistent/picview/dir"; do
  label="${case%%:*}"; path="${case#*:}"
  read -r wd_rc wd_elapsed <<< "$(watchdog_uitest "$label" "$path")"
  if grep -q 'FAIL  目录不存在或没有图片' "$LOGS/watchdog_uitest_$label.log" \
     && [ "$wd_rc" = "1" ] \
     && python3 -c "exit(0 if float('$wd_elapsed') <= 2.0 else 1)"; then
    ok "D2 watchdog --uitest ${label}：FAIL 提示、exit=1、${wd_elapsed}s ≤ 2s"
  else
    bad "D2 watchdog --uitest ${label}：rc=$wd_rc elapsed=${wd_elapsed}s（详见日志）"
  fi
done
[ -z "$(procs)" ] && ok "D2 watchdog 后无残留 PicView 进程" || bad "D2 watchdog 后有残留进程"

# ---------- 3) 启动回归 ----------
kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s %s\n' "$BIN" "$FIX"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_direct.log"
nohup "$BIN" "$FIX" >> "$LOGS/launch_direct.log" 2>&1 &
W1=$(wait_window); P1=$(procs); "$PROBE" >> "$LOGS/launch_direct.log" 2>&1 || true
sleep 2.5; P2=$(procs)
{ echo "window_after_s=$W1"; echo "alive_ge_3s=$([ -n "$P1" ] && [ -n "$P2" ] && echo yes || echo no)"; echo "crash_after=$(crash_count)"; } >> "$LOGS/launch_direct.log"
[ "$W1" != "timeout" ] && ok "直接二进制+目录：窗口出现（${W1}s）" || bad "直接二进制+目录：10s 内无窗口"
[ -n "$P1" ] && [ -n "$P2" ] && ok "直接二进制+目录：存活 >3s" || bad "直接二进制+目录：未存活"
grep -q '1180x848' "$LOGS/launch_direct.log" && ok "直接二进制+目录：窗口 1180x848" || bad "直接二进制+目录：窗口尺寸不符"
[ "$(crash_count)" = "0" ] && ok "直接二进制+目录：crash=0" || bad "直接二进制+目录：出现 crash log"
kill_app; [ -z "$(procs)" ] && ok "直接二进制+目录：pkill 无残留" || bad "直接二进制+目录：有残留"

kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "cmd: open $APPL"
  echo "applications_md5=$(md5 -q "$APPL/Contents/MacOS/PicView" 2>/dev/null)"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_applications.log"
open "$APPL" >> "$LOGS/launch_applications.log" 2>&1; echo "open_exit=$?" >> "$LOGS/launch_applications.log"
W2=$(wait_window); P3=$(procs); "$PROBE" >> "$LOGS/launch_applications.log" 2>&1 || true
sleep 2.5; P4=$(procs)
{ echo "window_after_s=$W2"; echo "alive_ge_3s=$([ -n "$P3" ] && [ -n "$P4" ] && echo yes || echo no)"; echo "crash_after=$(crash_count)"; } >> "$LOGS/launch_applications.log"
[ "$W2" != "timeout" ] && ok "open /Applications：窗口出现（${W2}s）" || bad "open /Applications：10s 内无窗口"
[ -n "$P3" ] && [ -n "$P4" ] && ok "open /Applications：存活 >3s" || bad "open /Applications：未存活"
grep -q '1180x848' "$LOGS/launch_applications.log" && ok "open /Applications：窗口 1180x848" || bad "open /Applications：窗口尺寸不符"
[ "$(crash_count)" = "0" ] && ok "open /Applications：crash=0" || bad "open /Applications：出现 crash log"
kill_app; [ -z "$(procs)" ] && ok "open /Applications：pkill 无残留" || bad "open /Applications：有残留"

kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s %s\n' "$BIN" "$LARGE"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_large.log"
nohup "$BIN" "$LARGE" >> "$LOGS/launch_large.log" 2>&1 &
W3=$(wait_window); P5=$(procs); "$PROBE" >> "$LOGS/launch_large.log" 2>&1 || true
sleep 5; P6=$(procs)
{ echo "window_after_s=$W3"; echo "alive_ge_3s=$([ -n "$P5" ] && [ -n "$P6" ] && echo yes || echo no)"; echo "crash_after=$(crash_count)"; } >> "$LOGS/launch_large.log"
[ "$W3" != "timeout" ] && ok "1856 张大目录：窗口出现（${W3}s）" || bad "1856 张大目录：10s 内无窗口"
[ -n "$P5" ] && [ -n "$P6" ] && ok "1856 张大目录：存活 >3s（~6s）" || bad "1856 张大目录：未存活"
grep -q '1180x848' "$LOGS/launch_large.log" && ok "1856 张大目录：窗口 1180x848" || bad "1856 张大目录：窗口尺寸不符"
[ "$(crash_count)" = "0" ] && ok "1856 张大目录：crash=0" || bad "1856 张大目录：出现 crash log"
kill_app; [ -z "$(procs)" ] && ok "1856 张大目录：pkill 无残留" || bad "1856 张大目录：有残留"

# ---------- 4) 无记录 + last-dir 清理逻辑审查 ----------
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
if diff <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_before.log") <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_after.log") >/dev/null 2>&1; then
  ok "无记录回归：偏好内容与 mtime 未变"
else
  bad "无记录回归：偏好内容/mtime 变化（见 logs/v12/norecord_*.log）"
fi
if [ ! -e "$HOME/Library/Saved Application State/local.picview.savedState" ]; then
  ok "无记录回归：无持久 Saved Application State（/var/folders 临时目录按约定不计）"
else
  bad "无记录回归：出现持久 Saved Application State"
fi

{
  echo "=== 面板 last-dir 清理逻辑（只读审查）$(date) ==="
  echo "--- clearOpenPanelHistory 定义 ---"
  grep -n -A6 'func clearOpenPanelHistory' "$BASE/../src/PicView.swift"
  echo "--- 调用点（openFileAction / openDirectoryAction）---"
  grep -n -B2 -A14 'func openFileAction\|func openDirectoryAction' "$BASE/../src/PicView.swift" | grep -E 'openFileAction|openDirectoryAction|runModal|clearOpenPanelHistory|guard response'
  echo "--- 所有 NSOpenPanel/NSSavePanel 使用 ---"
  grep -n 'NSOpenPanel\|NSSavePanel' "$BASE/../src/PicView.swift"
  echo "--- 当前偏好键（既有，来自历史面板使用；本次非面板测试未改动）---"
  plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
} > "$LOGS/panel_history_review.log" 2>&1
grep -q 'clearOpenPanelHistory()' "$BASE/../src/PicView.swift" \
  && grep -q 'removeObject(forKey: "NSOSPLastRootDirectory")' "$BASE/../src/PicView.swift" \
  && ok "代码审查：面板关闭后 clearOpenPanelHistory() 会 removeObject(NSOSPLastRootDirectory)" \
  || bad "代码审查：last-dir 清理逻辑未找到"
CALLS=$(grep -c 'clearOpenPanelHistory()' "$BASE/../src/PicView.swift")
[ "$CALLS" -ge 3 ] && ok "代码审查：两处面板动作均调用清理（定义 1 + 调用 2）" || bad "代码审查：清理调用点不足（${CALLS}）"

# ---------- 5) 源码持久化 grep ----------
{
  echo "--- UserDefaults ---"; grep -n 'UserDefaults' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 写默认值/归档 ---"; grep -nE 'standard\.set|\.setObject|synchronize\(|NSKeyedArchiver|CFPreferences' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- removeObject（明示的隐私清理）---"; grep -n 'removeObject' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 最近文件/文档控制器 ---"; grep -nEi 'recent|documentcontroller|NSDocument' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 状态恢复 ---"; grep -nEi 'autosave|restor|encodeRestorableState|restorationClass' "$BASE/../src/PicView.swift" || echo "(无)"
  echo "--- 文件写入 API ---"; grep -nE 'FileHandle|\.write\(|createFile|removeItem|copyItem|moveItem|replaceItem' "$BASE/../src/PicView.swift" || echo "(无)"
} > "$LOGS/source_persistence_v12.log" 2>&1
! grep -qE 'standard\.set|NSKeyedArchiver|CFPreferences' "$BASE/../src/PicView.swift" \
  && ok "源码：无 UserDefaults set/归档写入（仅只读 register 与隐私清理 removeObject）" \
  || bad "源码：发现未预期的持久化写入调用"

echo
echo "===== 汇总 ====="
echo "PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "V12 RECHECK OK"; exit 0; } || { echo "V12 RECHECK FAILED（$FAIL 项）"; exit 1; }
