#!/bin/bash
# PicView v1.1 增量验收：启动回归 + 无记录回归（只读 app/源码；只写 验证/logs/v11/）
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$BASE/../dist/PicView.app"
BIN="$BUNDLE/Contents/MacOS/PicView"
APPL="/Applications/PicView.app"
FIX="$BASE/fixtures"
LARGE="$BASE/../../尋問姦-CG"
PROBE="$BASE/evidence/windowprobe"
LOGS="$BASE/logs/v11"
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
mkdir -p "$LOGS"
PASS=0; FAIL=0
ok()  { echo "PASS  $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $1"; FAIL=$((FAIL+1)); }
procs() { pgrep -fl "$PAT" 2>/dev/null | grep -v 'bash -c' || true; }
kill_app() { pkill -f "$PAT" 2>/dev/null; sleep 0.8; pkill -f "$PAT" 2>/dev/null; sleep 0.4; }
crash_count() { ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' '; }
wait_window() { # 等窗口出现，返回耗时（最多 10s）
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

echo "===== PicView v1.1 启动/无记录回归 $(date '+%Y-%m-%d %H:%M:%S') ====="

# 0) 身份
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "dist_md5=$(md5 -q "$BIN")"
  stat -f 'dist mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$BIN"
  echo "applications_md5=$(md5 -q "$APPL/Contents/MacOS/PicView" 2>/dev/null)"
  stat -f 'applications mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$APPL/Contents/MacOS/PicView" 2>/dev/null
  echo "src_lines=$(wc -l < "$BASE/../src/PicView.swift")"
  echo "src_md5=$(md5 -q "$BASE/../src/PicView.swift")"
  echo "large_dir_images=$(find "$LARGE" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' \) 2>/dev/null | wc -l | tr -d ' ')"
} > "$LOGS/identity.log" 2>&1

# 1) 直接二进制 + 目录（新 dist）
kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s %s\n' "$BIN" "$FIX"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_direct.log"
nohup "$BIN" "$FIX" >> "$LOGS/launch_direct.log" 2>&1 &
W1=$(wait_window)
P1=$(procs)
"$PROBE" >> "$LOGS/launch_direct.log" 2>&1 || true
sleep 2.5
P2=$(procs)
{
  echo "window_appeared_after_s=$W1"
  echo "proc_after_window=$P1"
  echo "proc_at_3.5s=$P2"
  echo "alive_ge_3s=$([ -n "$P1" ] && [ -n "$P2" ] && echo yes || echo no)"
  echo "crash_after=$(crash_count)"
} >> "$LOGS/launch_direct.log"
[ "$W1" != "timeout" ] && ok "直接二进制+目录：窗口出现（${W1}s）" || bad "直接二进制+目录：10s 内未出现窗口"
[ -n "$P1" ] && [ -n "$P2" ] && ok "直接二进制+目录：进程存活 >3s" || bad "直接二进制+目录：进程未存活"
grep -q '1200x828\|1180x848\|bounds=' "$LOGS/launch_direct.log" && ok "直接二进制+目录：窗口探针有窗口尺寸记录（见日志）" || bad "直接二进制+目录：探针无窗口记录"
[ "$(crash_count)" = "0" ] && ok "直接二进制+目录：crash log=0" || bad "直接二进制+目录：出现 crash log"
kill_app
[ -z "$(procs)" ] && ok "直接二进制+目录：pkill 后无残留" || bad "直接二进制+目录：仍有残留进程"

# 2) open /Applications/PicView.app（无参数 → 欢迎页）
kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  echo "cmd: open $APPL"
  echo "applications_md5=$(md5 -q "$APPL/Contents/MacOS/PicView" 2>/dev/null)"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_applications.log"
open "$APPL" >> "$LOGS/launch_applications.log" 2>&1
echo "open_exit=$?" >> "$LOGS/launch_applications.log"
W2=$(wait_window)
P3=$(procs)
"$PROBE" >> "$LOGS/launch_applications.log" 2>&1 || true
sleep 2.5
P4=$(procs)
{
  echo "window_appeared_after_s=$W2"
  echo "proc_after_window=$P3"
  echo "proc_at_3.5s=$P4"
  echo "alive_ge_3s=$([ -n "$P3" ] && [ -n "$P4" ] && echo yes || echo no)"
  echo "crash_after=$(crash_count)"
} >> "$LOGS/launch_applications.log"
[ "$W2" != "timeout" ] && ok "open /Applications：窗口出现（${W2}s）" || bad "open /Applications：10s 内未出现窗口"
[ -n "$P3" ] && [ -n "$P4" ] && ok "open /Applications：进程存活 >3s" || bad "open /Applications：进程未存活"
[ "$(crash_count)" = "0" ] && ok "open /Applications：crash log=0" || bad "open /Applications：出现 crash log"
kill_app
[ -z "$(procs)" ] && ok "open /Applications：pkill 后无残留" || bad "open /Applications：仍有残留进程"

# 3) 1856 张大目录（新 dist）
kill_app
{
  date '+date=%Y-%m-%d %H:%M:%S'
  printf 'cmd: %s %s\n' "$BIN" "$LARGE"
  echo "crash_before=$(crash_count)"
} > "$LOGS/launch_large.log"
nohup "$BIN" "$LARGE" >> "$LOGS/launch_large.log" 2>&1 &
W3=$(wait_window)
P5=$(procs)
"$PROBE" >> "$LOGS/launch_large.log" 2>&1 || true
sleep 5
P6=$(procs)
{
  echo "window_appeared_after_s=$W3"
  echo "proc_after_window=$P5"
  echo "proc_at_6s=$P6"
  echo "alive_ge_3s=$([ -n "$P5" ] && [ -n "$P6" ] && echo yes || echo no)"
  echo "crash_after=$(crash_count)"
} >> "$LOGS/launch_large.log"
[ "$W3" != "timeout" ] && ok "1856 张大目录：窗口出现（${W3}s）" || bad "1856 张大目录：10s 内未出现窗口"
[ -n "$P5" ] && [ -n "$P6" ] && ok "1856 张大目录：进程存活 >3s（实际 ~6s）" || bad "1856 张大目录：进程未存活"
[ "$(crash_count)" = "0" ] && ok "1856 张大目录：crash log=0" || bad "1856 张大目录：出现 crash log"
kill_app
[ -z "$(procs)" ] && ok "1856 张大目录：pkill 后无残留" || bad "1856 张大目录：仍有残留进程"

# 4) 无记录回归：GUI 前后对比
snapshot() {
  local out="$1"
  {
    echo "=== $2 $(date '+%Y-%m-%d %H:%M:%S') ==="
    for pat in \
      "$HOME/Library/Preferences/local.picview"* \
      "$HOME/Library/Preferences/ByHost/local.picview"* \
      "$HOME/Library/Saved Application State/local.picview"* \
      "$HOME/Library/Application Support/local.picview"* \
      "$HOME/Library/Caches/local.picview"* ; do
      echo "--- $pat"
      ls -lad "$pat" 2>&1
    done
    echo "--- plutil"
    plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
    echo "--- defaults"
    defaults read local.picview 2>&1
    echo "--- stat"
    stat -f '%N mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$HOME/Library/Preferences/local.picview.plist" 2>&1
  } > "$out"
}
snapshot "$LOGS/norecord_before.log" "T_before（启动回归前）"
# 触发一次「打开目录」的正常浏览路径（不弹面板）
kill_app
nohup "$BIN" "$FIX" >/dev/null 2>&1 &
sleep 2.0
kill_app
snapshot "$LOGS/norecord_after.log" "T_after（启动回归后）"
if diff <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_before.log") <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_after.log") >/dev/null 2>&1; then
  ok "无记录回归：偏好内容与 mtime 未变"
else
  bad "无记录回归：偏好内容/mtime 变化（见 logs/v11/norecord_*.log）"
fi
if [ ! -e "$HOME/Library/Saved Application State/local.picview.savedState" ]; then
  ok "无记录回归：无 Saved Application State"
else
  bad "无记录回归：出现 Saved Application State"
fi
# /var/folders 临时 savedState（系统临时，不算持久记录）
TMP_SS=$(ls -d "$TMPDIR"/local.picview.savedState 2>/dev/null || true)
{
  echo "temp_savedState=${TMP_SS:-（无）}"
  if [ -n "$TMP_SS" ]; then find "$TMP_SS" -maxdepth 2 -type f 2>/dev/null | head; fi
} >> "$LOGS/norecord_after.log"

# 5) 源码持久化写入 grep
SRC="$BASE/../src/PicView.swift"
{
  echo "--- UserDefaults ---"
  grep -n 'UserDefaults' "$SRC" || echo "(无)"
  echo "--- 写默认值/归档 ---"
  grep -nE '\.set\(|\.setObject|\.setValue|synchronize\(|NSKeyedArchiver|CFPreferences|write\(to' "$SRC" || echo "(无)"
  echo "--- 最近文件/文档控制器 ---"
  grep -nEi 'recent|documentcontroller|NSDocument' "$SRC" || echo "(无)"
  echo "--- 状态恢复 ---"
  grep -nEi 'autosave|restor|encodeRestorableState|restorationClass' "$SRC" || echo "(无)"
  echo "--- 文件写入 API ---"
  grep -nE 'FileHandle|\.write\(|createFile|removeItem|copyItem|moveItem|replaceItem' "$SRC" || echo "(无)"
} > "$LOGS/source_persistence_v11.log" 2>&1
grep -q 'register(defaults' "$SRC" && ! grep -qE 'standard\.set|synchronize\(|NSKeyedArchiver' "$SRC" \
  && ok "源码：仅只读 register，无 UserDefaults/归档写入" || bad "源码：发现持久化写入调用"

echo
echo "===== 汇总 ====="
echo "PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "V11 LAUNCH/NORECORD OK"; exit 0; } || { echo "V11 LAUNCH/NORECORD FAILED（$FAIL 项）"; exit 1; }
