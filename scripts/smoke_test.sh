#!/bin/bash
# 幕客启动/搜索冒烟测试：冷启动骨架、热启动缓存、⌘F 搜索回车、启动埋点。
# 用法：scripts/smoke_test.sh [--no-build] [--no-cold]
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/ReelMac.app"
DATA="$HOME/Library/Application Support/ReelMac"
CACHE="$DATA/page_cache"
WORK="${TMPDIR:-/tmp}/reelmac-smoke-$$"
BUILD=1
COLD=1
for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --no-cold) COLD=0 ;;
  esac
done

mkdir -p "$WORK"
if [ -z "${SDKROOT:-}" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
             /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; break; fi
  done
fi
SWIFTC_BIN="$(command -v swiftc)"
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
  SWIFTC_BIN=/Library/Developer/CommandLineTools/usr/bin/swiftc
fi
OCR="$WORK/ocr"
"$SWIFTC_BIN" "$ROOT/scripts/ocr.swift" -o "$OCR" >/dev/null 2>&1 || { echo "FAIL: compile ocr.swift"; exit 1; }

fail=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fail=1; }
ocr_text() { "$OCR" "$1" 2>/dev/null; }
grep_ocr() { ocr_text "$1" | grep -qE "$2"; }
front_app() {
  osascript -e 'tell application "System Events" to set frontmost of first process whose name is "ReelMac" to true' >/dev/null 2>&1 || true
  sleep 0.35
}

cd "$ROOT" || exit 1
if [ "$BUILD" = "1" ]; then
  echo "== build/package =="
  ./scripts/build.sh >/dev/null 2>&1 || { echo "FAIL: build"; exit 1; }
  ./scripts/package_app.sh >/dev/null 2>&1 || { echo "FAIL: package"; exit 1; }
fi

pkill -x ReelMac >/dev/null 2>&1 || true
sleep 1
rm -f "$DATA/startup_trace.json"

# ---- 冷启动：无首页缓存，应显示骨架/版块标题，不能出现旧版加载转圈 ----
if [ "$COLD" = "1" ]; then
  echo "== cold start (no home cache) =="
  BK="$WORK/backup"
  mkdir -p "$BK"
  for f in "$DATA/home_cache.json" "$DATA/rank_cache.json" "$CACHE/home_snapshot.json" "$CACHE/home_boards.json"; do
    [ -f "$f" ] && mv "$f" "$BK/" 2>/dev/null
  done
  open -n "$APP"
  sleep 1.1
  screencapture -x "$WORK/cold.png"
  if grep_ocr "$WORK/cold.png" "为你推荐|今日热播|新剧上线|推荐榜"; then
    pass "cold first frame shows home section titles/skeleton"
  else
    fail "cold first frame has no home section titles"
  fi
  if grep_ocr "$WORK/cold.png" "加载首页推荐"; then
    fail "cold first frame still shows old loading ProgressView text"
  else
    pass "cold first frame has no old loading spinner text"
  fi
  shown=0
  for _ in $(seq 1 30); do
    if [ -f "$CACHE/home_snapshot.json" ]; then
      shown=$(python3 -c "import json,sys; print(len(json.load(open(sys.argv[1])).get('shown',[])))" "$CACHE/home_snapshot.json" 2>/dev/null || echo 0)
    fi
    [ "${shown:-0}" -ge 12 ] && break
    sleep 1
  done
  if [ -f "$CACHE/home_snapshot.json" ]; then
    if [ "${shown:-0}" -ge 12 ]; then
      pass "cold start built home snapshot (shown=$shown)"
    else
      fail "cold start snapshot shown too small (shown=$shown)"
    fi
  else
    fail "cold start did not persist home_snapshot.json"
  fi
  # 恢复冷启动前备份，避免覆盖用户现有缓存
  pkill -x ReelMac >/dev/null 2>&1 || true
  sleep 1
  for f in "$BK"/*; do
    [ -f "$f" ] || continue
    base="$(basename "$f")"
    case "$base" in
      home_cache.json|rank_cache.json) mv "$f" "$DATA/" 2>/dev/null ;;
      *) mv "$f" "$CACHE/" 2>/dev/null ;;
    esac
  done
fi

# ---- 热启动：有缓存应快速出现首页内容 ----
echo "== warm start =="
rm -f "$DATA/startup_trace.json"
open "$APP"
sleep 1.6
screencapture -x "$WORK/warm.png"
if grep_ocr "$WORK/warm.png" "为你推荐|推荐榜|今日热播|播放"; then
  pass "warm start first frame shows cached home content"
else
  fail "warm start first frame missing home content"
fi
if grep_ocr "$WORK/warm.png" "加载首页推荐|加载首页"; then
  fail "warm start still shows loading placeholder"
else
  pass "warm start has no loading placeholder"
fi

# ---- ⌘F 搜索 + 回车 ----
echo "== Cmd+F search + Enter =="
front_app
osascript -e 'tell application "System Events" to keystroke "f" using command down' >/dev/null 2>&1 || true
sleep 0.4
printf '短剧' | pbcopy
osascript -e 'tell application "System Events" to keystroke "a" using command down' \
          -e 'delay 0.1' \
          -e 'tell application "System Events" to keystroke "v" using command down' \
          -e 'delay 0.2' \
          -e 'tell application "System Events" to key code 36' >/dev/null 2>&1 || true
sleep 1.0
screencapture -x "$WORK/search_mid.png"
if grep_ocr "$WORK/search_mid.png" "搜索中|全[0-9]+集|短剧"; then
  pass "Cmd+F focused search and Enter triggered search"
else
  fail "Cmd+F search/Enter did not show search activity"
fi
sleep 3
screencapture -x "$WORK/search_done.png"
if grep_ocr "$WORK/search_done.png" "已显示全部|加载更多|全[0-9]+集|短剧"; then
  pass "search results rendered"
else
  fail "search results missing after Enter"
fi

# ---- 启动埋点与缓存总量 ----
echo "== startup trace & cache =="
if [ -f "$DATA/startup_trace.json" ]; then
  names=$(python3 -c "import json,sys; print(','.join(x['name'] for x in json.load(open(sys.argv[1]))))" "$DATA/startup_trace.json" 2>/dev/null || true)
  echo "trace: $names"
  echo "$names" | grep -q "stateInitEnd" && pass "startup trace has stateInitEnd" || fail "startup trace missing stateInitEnd"
  echo "$names" | grep -q "rootAppear" && pass "startup trace has rootAppear" || fail "startup trace missing rootAppear"
  echo "$names" | grep -q "homeAppear" && pass "startup trace has homeAppear" || fail "startup trace missing homeAppear"
else
  fail "startup_trace.json missing"
fi
total=$(du -sk "$CACHE" 2>/dev/null | awk '{print $1}')
if [ "${total:-0}" -le 51200 ]; then
  pass "page_cache size under 50MB (${total:-0}KB)"
else
  fail "page_cache exceeds 50MB (${total}KB)"
fi

if [ "$fail" = "0" ]; then
  echo "SMOKE TEST: ALL PASS"
else
  echo "SMOKE TEST: FAILED"
fi
exit "$fail"
