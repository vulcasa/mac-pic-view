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
LOGS="$BASE/logs/v13"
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

echo "===== PicView v1.3 启动/无记录回归 $(date '+%Y-%m-%d %H:%M:%S') ====="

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
[ "$A_MD5" = "ab55364a75111aef31f091f528da89f1" ] && ok "app md5=ab55364a…（实际 ${A_MD5}）" || bad "app md5 不符（${A_MD5}）"
[ "$AV" = "1.3" ] && [ "$BV" = "5" ] && ok "版本 1.3/build 5" || bad "版本不符（$AV/${BV}）"
[ "$SRC_LINES" = "2492" ] && ok "源码 2492 行（wc -l；任务描述 2491）" || bad "源码行数不符（${SRC_LINES}）"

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
  {
    echo "window_after_s=$w"
    echo "alive_ge_3s=$([ -n "$p1" ] && [ -n "$p2" ] && echo yes || echo no)"
    echo "crash_after=$(crash_count)"
  } >> "$log"
  [ "$w" != "timeout" ] && ok "${label}：窗口出现（${w}s）" || bad "${label}：10s 内无窗口"
  [ -n "$p1" ] && [ -n "$p2" ] && ok "${label}：存活 >3s" || bad "${label}：未存活"
  [ "$(crash_count)" = "0" ] && ok "${label}：crash=0" || bad "${label}：出现 crash log"
  grep -q '1180x848' "$log" && ok "${label}：窗口 1180x848" || bad "${label}：窗口尺寸不符"
  if grep -q 'Unable to simultaneously satisfy constraints' "$log"; then bad "${label}：出现 Auto Layout 约束冲突告警"; else ok "${label}：无 Auto Layout 约束冲突告警"; fi
  kill_app
  [ -z "$(procs)" ] && ok "${label}：pkill 无残留" || bad "${label}：有残留"
}

launch_test openapp_image open-app "$FIX/IMG_2.JPG"
launch_test openapp_folder open-app "$FIX"
launch_test direct_dir direct "$FIX"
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
if diff <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_before.log") <(grep -vE '^(---|ls:|===)' "$LOGS/norecord_after.log") >/dev/null 2>&1; then
  ok "无记录回归：偏好内容与 mtime 未变"
else
  bad "无记录回归：偏好内容/mtime 变化"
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
! grep -qE 'standard\.set|NSKeyedArchiver|CFPreferences' "$BASE/../src/PicView.swift" \
  && ok "源码：无 UserDefaults set/归档写入（仅只读 register 与 last-dir 清理）" \
  || bad "源码：发现未预期持久化写入"
grep -q 'toolbarBottomToStrip.isActive = true' "$BASE/../src/PicView.swift" && grep -q 'toolbarBottomToRoot.isActive = true' "$BASE/../src/PicView.swift" \
  && ok "代码审查：工具栏两条底部约束互斥切换（缩略图显隐）" || bad "代码审查：工具栏约束切换逻辑缺失"

echo
echo "===== 汇总 ====="
echo "PASS=$PASS  FAIL=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "V13 RECHECK OK"; exit 0; } || { echo "V13 RECHECK FAILED（$FAIL 项）"; exit 1; }
