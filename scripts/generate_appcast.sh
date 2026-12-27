#!/usr/bin/env bash
# 用 Sparkle 官方 generate_appcast 为 dist/release 里的 DMG 生成签名 appcast.xml。
#
# 用法：
#   SPARKLE_FEED_URL="https://your.domain/guoduomac/appcast.xml" ./scripts/generate_appcast.sh
# 私钥优先级：SPARKLE_PRIVATE_KEY（env） > SPARKLE_PRIVATE_KEY_FILE > ~/.guoduomac-sparkle/sparkle_private_key.txt
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DIR="${RELEASE_DIR:-$ROOT/dist/release}"
GEN="$ROOT/Vendor/SparkleDist/bin/generate_appcast"
KEY_FILE="${SPARKLE_PRIVATE_KEY_FILE:-$HOME/.config/reelmac/sparkle_private_key}"

if [ ! -x "$GEN" ]; then
    echo "ERROR: 找不到 $GEN，请先下载 Sparkle 2 发行包到 Vendor/SparkleDist" >&2
    exit 1
fi
if [ -z "${SPARKLE_PRIVATE_KEY:-}" ] && [ ! -f "$KEY_FILE" ]; then
    echo "ERROR: 找不到 Ed25519 更新私钥 $KEY_FILE（也不要把私钥提交进仓库）" >&2
    exit 1
fi

FEED_URL="${SPARKLE_FEED_URL:-}"
if [ -z "$FEED_URL" ]; then
    FEED_URL="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$ROOT/Resources/Info.plist" 2>/dev/null || true)"
fi
PREFIX="${SPARKLE_DOWNLOAD_PREFIX:-${FEED_URL%/*}/}"
if [[ "$FEED_URL" != http* ]]; then
    echo "WARN: 未配置有效的 SPARKLE_FEED_URL，appcast 中的 enclosure URL 将只有文件名"
    PREFIX=""
fi

ARGS=(--ed-key-file "$KEY_FILE" --download-url-prefix "$PREFIX" --embed-release-notes)
if [ -n "${SPARKLE_LINK:-}" ]; then ARGS+=(--link "$SPARKLE_LINK"); fi
if [ -n "${SPARKLE_VERSIONS:-}" ]; then ARGS+=(--versions "$SPARKLE_VERSIONS"); fi

"$GEN" "${ARGS[@]}" "$RELEASE_DIR"

APPCAST="$RELEASE_DIR/appcast.xml"
if [ ! -f "$APPCAST" ]; then
    echo "ERROR: 未生成 $APPCAST（$RELEASE_DIR 中需要有 .dmg 或 .zip）" >&2
    exit 1
fi
python3 - "$APPCAST" <<'PY'
import sys, xml.etree.ElementTree as ET
p = sys.argv[1]
root = ET.parse(p).getroot()
ns = {'s': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}
items = root.findall('.//item')
print(f"APPCAST: {p} · {len(items)} item(s)")
for it in items:
    ver = it.findtext('s:version', default='?', namespaces=ns)
    short = it.findtext('s:shortVersionString', default='', namespaces=ns)
    enc = it.find('enclosure')
    url = enc.attrib.get('url','') if enc is not None else ''
    sig = enc.attrib.get('{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature','') if enc is not None else ''
    print(f"  v{short or ver} (build {ver}) -> {url}  edSignature={len(sig)} chars")
PY
