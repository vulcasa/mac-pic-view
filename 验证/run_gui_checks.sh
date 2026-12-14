#!/bin/bash
# PicView GUI 启动验收 + 无浏览记录验收
# 只读 dist 里的 app；只写 验证/logs/
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$BASE/../dist/PicView.app"
LOGS="$BASE/logs"
CRASH="$HOME/Library/Logs/DiagnosticReports"
PAT='PicView.app/Contents/MacOS/PicView'
PREFS="$HOME/Library/Preferences/local.picview.plist"
mkdir -p "$LOGS"

snapshot() { # $1 = 标签
  local out="$LOGS/norecord_$1.log"
  {
    echo "=== 无浏览记录快照 [$1] $(date '+%Y-%m-%d %H:%M:%S') ==="
    for pat in \
      "$HOME/Library/Preferences/local.picview"* \
      "$HOME/Library/Preferences/ByHost/local.picview"* \
      "$HOME/Library/Saved Application State/local.picview"* \
      "$HOME/Library/Application Support/local.picview"* \
      "$HOME/Library/Caches/local.picview"* ; do
      echo "--- pattern: $pat"
      ls -lad "$pat" 2>&1
    done
    echo "--- plutil -p $PREFS"
    plutil -p "$PREFS" 2>&1
    echo "--- defaults read local.picview"
    defaults read local.picview 2>&1
    echo "--- stat $PREFS"
    stat -f '%N mtime=%Sm size=%z' -t '%Y-%m-%d %H:%M:%S' "$PREFS" 2>&1
  } > "$out"
  echo "  → norecord_$1.log"
}

crash_check() { # $1 = 标签
  local tag="$1"
  {
    echo "--- crash logs [$tag] $(date '+%Y-%m-%d %H:%M:%S')"
    ls -lad "$CRASH"/PicView* 2>&1
    echo "count=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
  } >> "$LOGS/launch_crash.log"
}

kill_app() {
  pkill -f "$PAT" 2>/dev/null
  sleep 1
  if pgrep -f "$PAT" >/dev/null 2>&1; then
    echo "  WARN 仍有残留进程，再发 TERM"
    pkill -f "$PAT" 2>/dev/null; sleep 1
  fi
  echo "  残留进程数=$(pgrep -f "$PAT" 2>/dev/null | wc -l | tr -d ' ')"
}

launch_test() { # launch_test <标签> <参数...>
  local label="$1"; shift
  local log="$LOGS/launch_$label.log"
  echo "===== 启动测试 [$label] $(date '+%Y-%m-%d %H:%M:%S') ====="
  kill_app >> "$log" 2>&1
  : > "$log"
  {
    date '+date=%Y-%m-%d %H:%M:%S'
    printf 'cmd: open %q --args' "$BUNDLE"
    printf ' %q' "$@"; echo
    echo "crash_count_before=$(ls "$CRASH"/PicView* 2>/dev/null | wc -l | tr -d ' ')"
  } > "$log"
  open "$BUNDLE" --args "$@" >> "$log" 2>&1
  local open_ec=$?
  echo "open_exit=$open_ec" >> "$log"
  crash_check "before_$label"
  sleep 1
  local pid1; pid1=$(pgrep -f "$PAT" | head -1)
  sleep 3
  local pid2; pid2=$(pgrep -f "$PAT" | head -1)
  {
    echo "pid_at_1s=$pid1"
    echo "pid_at_4s=$pid2"
    echo "alive_ge_3s=$([ -n "$pid1" ] && [ -n "$pid2" ] && echo yes || echo no)"
    echo "same_pid=$([ -n "$pid1" ] && [ "$pid1" = "$pid2" ] && echo yes || echo no)"
  } >> "$log"
  echo "  open_exit=$open_ec pid1=$pid1 pid2=$pid2 alive_ge_3s=$([ -n "$pid1" ] && [ -n "$pid2" ] && echo yes || echo no)"
  # 附带记录 LaunchServices 视角（不依赖辅助功能权限）
  lsappinfo info -only bundleID,pid,ASN -app local.picview >> "$log" 2>&1 || true
  crash_check "after_$label"
  echo "  → launch_$label.log"
  kill_app >> "$log" 2>&1
  cat "$log" | sed 's/^/    /'
}

echo "===== PicView GUI 验收 $(date '+%Y-%m-%d %H:%M:%S') ====="
echo "BUNDLE=$BUNDLE"
md5 "$BUNDLE/Contents/MacOS/PicView" | sed 's/^/MD5 /'

snapshot T1_before_gui
: > "$LOGS/launch_crash.log"
crash_check baseline
echo

launch_test A_dir             "$BASE/fixtures"
launch_test B_single_file     "$BASE/fixtures/IMG_2.JPG"
launch_test C_path_with_space "$BASE/fixtures with spaces/子 目录 🍃/图 片 😀.png"
launch_test D_dir_with_space  "$BASE/fixtures with spaces"
launch_test E_empty_dir       "$BASE/fixtures_empty"

chmod 000 "$BASE/fixtures_locked"
launch_test F_locked_root     "$BASE/fixtures_locked"

echo
snapshot T2_after_gui
crash_check final
echo
echo "===== 无浏览记录文件对比（T1 vs T2）====="
diff <(sed 's/^=== .*//' "$LOGS/norecord_T1_before_gui.log") \
     <(sed 's/^=== .*//' "$LOGS/norecord_T2_after_gui.log") && echo "T1/T2 快照内容一致"
echo
echo "===== 源码持久化写入 grep ====="
SRC="$BASE/../src/PicView.swift"
{
  echo "--- UserDefaults / 最近文件 / 窗口恢复 / 状态保存 ---"
  grep -nE 'UserDefaults|NSRecent|recentDocument|RecentDocument|autosave|Autosave|isRestorable|Restoration|restorable|encodeRestorableState|NSDocumentController|standard\.set|synchronize\(|NSKeyedArchiver|CFPreferences' "$SRC" || echo "(无匹配)"
  echo
  echo "--- 文件写入 API ---"
  grep -nE '\.write\(|createFile|removeItem|copyItem|moveItem|replaceItem|FileHandle|NSData.*write|writeTo' "$SRC" || echo "(无匹配)"
} | tee "$LOGS/source_persistence_grep.log"

echo
echo "===== Info.plist 文档类型/最近文件声明 ====="
plutil -p "$BUNDLE/Contents/Info.plist" | tee "$LOGS/info_plist.log" | grep -iE 'DocumentTypes|Recent|Restor|Persist' || echo "Info.plist 无 CFBundleDocumentTypes / 最近文件 / 恢复 相关声明"

echo
echo "GUI 验收结束 $(date '+%Y-%m-%d %H:%M:%S')"
