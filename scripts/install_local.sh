#!/usr/bin/env bash
# 按系统语言把幕客安装到 /Applications：
# 中文系统 -> 幕客.app；其他语言 -> ReelMac.app。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$ROOT/dist/ReelMac.app}"
if [ ! -d "$SRC" ]; then
    echo "ERROR: 找不到 $SRC，请先运行 ./scripts/package_app.sh" >&2
    exit 1
fi
LANG_RAW="$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' "(),' | grep -m1 . || true)"
if [[ "$LANG_RAW" == zh* ]]; then
    NAME="幕客.app"
else
    NAME="ReelMac.app"
fi
DEST="/Applications/$NAME"
pkill -x ReelMac 2>/dev/null || true
sleep 1
rm -rf "$DEST"
ditto "$SRC" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
open "$DEST"
echo "INSTALLED: $DEST"
