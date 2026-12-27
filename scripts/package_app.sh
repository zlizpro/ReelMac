#!/usr/bin/env bash
# 打包可安装的 GuoDuoMac.app（本地开发用 ad-hoc 签名）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build.sh" -c release
APP="$ROOT/dist/GuoDuoMac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/GuoDuoMac" "$APP/Contents/MacOS/GuoDuoMac"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Sources/GuoDuoKit/Resources/companion.html" "$APP/Contents/Resources/companion.html"
if [ -d "$ROOT/.build/release/GuoDuoMac_GuoDuoKit.bundle" ]; then
    cp -R "$ROOT/.build/release/GuoDuoMac_GuoDuoKit.bundle" "$APP/Contents/Resources/"
fi
chmod +x "$APP/Contents/MacOS/GuoDuoMac"
codesign --force --deep --sign - "$APP"
echo "PACKED: $APP"
