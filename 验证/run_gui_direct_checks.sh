#!/bin/bash
# PicView GUI 直接启动验收（绕过 open --args 的环境限制）：
# 以 `PicView.app/Contents/MacOS/PicView <参数>` 启动，检查进程存活、窗口出现、无 crash log。
# 只读 dist 的 app；只写 验证/logs/
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BIN="$BASE/../dist/PicView.app/Contents/MacOS/PicView"
PROBE="$BASE/evidence/windowprobe"
LOGS="$BASE/logs"
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
mkdir -p "$LOGS"

procs() { pgrep -fl "$PAT" 2>/dev/null | grep -v 'bash -c' || true; }

kill_app() {
  pkill -f "$PAT" 2>/dev/null
  sleep 0.8
  pkill -f "$PAT" 2>/dev/null
  sleep 0.5
}

launch_direct() { # launch_direct <标签> <参数...>
  local label="$1"; shift
  local log="$LOGS/gui_direct_$label.log"
  kill_app
  : > "$log"
  {
    date '+date=%Y-%m-%d %H:%M:%S'
    printf 'cmd: %s' "$BIN"; printf ' %s' "$@"; echo
    echo "crash_before=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
  } > "$log"
  nohup "$BIN" "$@" >> "$log" 2>&1 &
  local launcher=$!
  sleep 2
  local p1; p1=$(procs)
  "$PROBE" >> "$log" 2>&1 || true
  sleep 1.5
  local p2; p2=$(procs)
  {
    echo "proc_at_2s=$p1"
    echo "proc_at_3.5s=$p2"
    echo "alive_ge_3s=$([ -n "$p1" ] && [ -n "$p2" ] && echo yes || echo no)"
    echo "crash_after=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
  } >> "$log"
  echo "[$label]"
  sed -n '2,9p' "$log" | sed 's/^/    /'
  kill_app
  {
    echo "after_kill_proc=$(procs)"
  } >> "$log"
}

echo "===== PicView GUI 直接启动验收 $(date '+%Y-%m-%d %H:%M:%S') ====="
md5 "$BIN" | sed 's/^/MD5 /'
echo

launch_direct A_dir            "$BASE/fixtures"
launch_direct B_single_file    "$BASE/fixtures/IMG_2.JPG"
launch_direct C_file_space     "$BASE/fixtures with spaces/子 目录 🍃/图 片 😀.png"
launch_direct D_dir_space      "$BASE/fixtures with spaces"
launch_direct E_empty_dir      "$BASE/fixtures_empty"
launch_direct G_bad_dir        "$BASE/fixtures_bad"

chmod 000 "$BASE/fixtures_locked"
launch_direct F_locked_root    "$BASE/fixtures_locked"

echo
echo "===== crash log 总检查 ====="
{
  date '+date=%Y-%m-%d %H:%M:%S'
  ls -lad "$CRASH"/PicView* 2>&1
  echo "crash_count=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
} | tee "$LOGS/crash_log_final.log"
echo
echo "===== 无浏览记录：GUI 之后 ====="
{
  for pat in \
    "$HOME/Library/Preferences/local.picview"* \
    "$HOME/Library/Preferences/ByHost/local.picview"* \
    "$HOME/Library/Saved Application State/local.picview"* \
    "$HOME/Library/Application Support/local.picview"* \
    "$HOME/Library/Caches/local.picview"* ; do
    ls -lad "$pat" 2>&1
  done
  echo "--- plutil -p"
  plutil -p "$HOME/Library/Preferences/local.picview.plist" 2>&1
  echo "--- defaults"
  defaults read local.picview 2>&1
  echo "--- stat"
  stat -f '%N mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$HOME/Library/Preferences/local.picview.plist" 2>&1
} | tee "$LOGS/norecord_T3_after_gui_direct.log"

echo
echo "GUI 直接启动验收结束 $(date '+%Y-%m-%d %H:%M:%S')"
