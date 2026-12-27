#!/usr/bin/env bash
# 一键发行：构建 -> 嵌入 Sparkle -> 签名/公证/DMG -> 生成签名 appcast.xml
#
# 本地演练：
#   ./scripts/release.sh
# 正式发布：
#   SPARKLE_FEED_URL="https://your.domain/guoduomac/appcast.xml" \
#   GUODUO_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE="ReelMac-Notary" \
#   ./scripts/release.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/package_app.sh"
"$ROOT/scripts/sign_and_notarize.sh"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
export SPARKLE_DOWNLOAD_PREFIX="${SPARKLE_DOWNLOAD_PREFIX:-https://github.com/zlizpro/ReelMac/releases/download/v${VERSION}/}"
"$ROOT/scripts/generate_appcast.sh"
echo "RELEASE READY: $ROOT/dist/release"
