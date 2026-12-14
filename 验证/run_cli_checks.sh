#!/bin/bash
# PicView CLI 验收：--scan / --selftest / --keytest + 边界扫描
# 只读 dist 里的 app，只写 验证/logs/
#
# 注意：工作区在 iCloud/File Provider 同步目录，同步层会把 chmod 000 异步重置成
# 700（目录）/400（文件），因此「权限拒绝」用例必须在 chmod 后立刻扫描，
# 并把当时观测到的 mode 写进日志与断言。
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
APP="$BASE/../dist/PicView.app/Contents/MacOS/PicView"
LOGS="$BASE/logs"
MAIN_LOCKED="$BASE/fixtures/L1 一层/无权限 000"
mkdir -p "$LOGS"

run() { # run <log> <label> <args...>；EXTRA 环境变量内容会写入日志头
  local log="$1" label="$2"; shift 2
  {
    date '+date=%Y-%m-%d %H:%M:%S'
    printf 'cmd: %s' "$APP"; printf ' %s' "$@"; echo
  } > "$LOGS/$log"
  [ -n "${EXTRA:-}" ] && echo "$EXTRA" >> "$LOGS/$log"
  "$APP" "$@" >> "$LOGS/$log" 2>&1
  local ec=$?
  echo "exit=$ec" >> "$LOGS/$log"
  echo "[$label] exit=$ec  ${EXTRA:-}  → logs/$log"
}

echo "===== PicView CLI 验收 $(date '+%Y-%m-%d %H:%M:%S') ====="
echo "APP=$APP"
md5 "$APP" | sed 's/^/MD5 /'

# 主 fixture：扫描/selftest/keytest 都依赖「无权限子目录」在扫描时确实是 000
chmod 000 "$MAIN_LOCKED"
EXTRA="main_locked_mode=$(stat -f '%Sp' "$MAIN_LOCKED")" run scan.log "主 fixture --scan" --scan "$BASE/fixtures"

chmod 000 "$MAIN_LOCKED"
EXTRA="main_locked_mode=$(stat -f '%Sp' "$MAIN_LOCKED")" run selftest.log "主 fixture --selftest" --selftest "$BASE/fixtures"

chmod 000 "$MAIN_LOCKED"
EXTRA="main_locked_mode=$(stat -f '%Sp' "$MAIN_LOCKED")" run keytest.log "主 fixture --keytest" --keytest "$BASE/fixtures"

run scan_singlefile.log "扫描根=单文件"            --scan "$BASE/fixtures/IMG_2.JPG"
run scan_empty.log      "扫描根=空目录"            --scan "$BASE/fixtures_empty"

# 权限拒绝的扫描根：chmod 后立刻扫描并记录 mode
chmod 000 "$BASE/fixtures_locked"
EXTRA="locked_mode=$(stat -f '%Sp' "$BASE/fixtures_locked")" run scan_locked.log "扫描根=chmod000 目录" --scan "$BASE/fixtures_locked"

run scan_deep.log       "深层+长文件名"            --scan "$BASE/fixtures_deep"
run scan_spaces.log     "路径含空格/中文/emoji"    --scan "$BASE/fixtures with spaces"
run scan_bad.log        "含坏文件目录"             --scan "$BASE/fixtures_bad"
run scan_nonexistent.log "不存在的路径"            --scan "/nonexistent/picview/dir"

# 额外：错误文件路径下的 keytest（验证不可解码文件不崩溃、标题/索引仍正确）
run keytest_bad.log     "坏文件目录 --keytest"     --keytest "$BASE/fixtures_bad"

echo
echo "===== 主 fixture --selftest 输出 ====="
cat "$LOGS/selftest.log"
echo
echo "===== 主 fixture --keytest 输出 ====="
cat "$LOGS/keytest.log"
echo
echo "===== 断言 ====="
python3 "$BASE/check_scan.py"
rc=$?
echo
echo "check_scan.py exit=$rc"

# 权限用例结束后恢复目录/文件权限（否则 fixtures 删不掉；iCloud 同步层本身也可能把 000 还原成 700）
chmod 755 "$MAIN_LOCKED" 2>/dev/null || true
chmod 755 "$BASE/fixtures_locked" 2>/dev/null || true
chmod 644 "$BASE/fixtures_bad/unreadable.png" 2>/dev/null || true
echo "已恢复 fixtures 权限（$MAIN_LOCKED / fixtures_locked 755，unreadable.png 644）"
exit $rc
