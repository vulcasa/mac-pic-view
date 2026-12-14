#!/bin/bash
# 边界/错误路径验收：--keytest/--selftest 在空目录、不存在路径下的行为
# 期望：--keytest 会卡在 NSAlert 模态（需外部 kill），--selftest 失败但正常退出。
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
BIN="$BASE/../dist/PicView.app/Contents/MacOS/PicView"
LOGS="$BASE/logs"
mkdir -p "$LOGS"

run_with_timeout() { # run_with_timeout <标签> <超时秒> <参数...>
  local label="$1" tmo="$2"; shift 2
  local log="$LOGS/$label.log"
  local out="$LOGS/.$label.tmp"
  { date '+date=%Y-%m-%d %H:%M:%S'; printf 'cmd: %s' "$BIN"; printf ' %s' "$@"; echo; } > "$log"
  "$BIN" "$@" > "$out" 2>&1 &
  local pid=$!
  local i=0 ticks=$((tmo * 10))
  while [ "$i" -lt "$ticks" ]; do
    kill -0 "$pid" 2>/dev/null || break
    i=$((i + 1)); sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "verdict=HANG (>${tmo}s 未退出，被 kill -9)" >> "$log"
  else
    wait "$pid"; local ec=$?
    echo "verdict=EXIT exit=$ec" >> "$log"
  fi
  cat "$out" >> "$log"; rm -f "$out"
  echo "[$label] $(grep -o 'verdict=.*' "$log")"
}

echo "===== 边界/错误路径验收 $(date '+%Y-%m-%d %H:%M:%S') ====="
run_with_timeout keytest_empty        4 --keytest "$BASE/fixtures_empty"
run_with_timeout keytest_nonexistent  4 --keytest "/nonexistent/picview/dir"
run_with_timeout selftest_empty       4 --selftest "$BASE/fixtures_empty"
run_with_timeout scan_missing_arg     4 --scan
echo
echo "selftest_empty 输出："
sed -n '1,40p' "$LOGS/selftest_empty.log"
