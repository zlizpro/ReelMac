#!/usr/bin/env bash
# 打包可安装的 ReelMac.app（本地开发用 ad-hoc 签名）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build.sh" -c release
APP="$ROOT/dist/ReelMac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/ReelMac" "$APP/Contents/MacOS/ReelMac"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Sources/GuoDuoKit/Resources/companion.html" "$APP/Contents/Resources/companion.html"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/NOTICE" "$APP/Contents/Resources/NOTICE"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/app-icon.png" "$APP/Contents/Resources/app-icon.png"
if [ -d "$ROOT/.build/release/ReelMac_GuoDuoKit.bundle" ]; then
    cp -R "$ROOT/.build/release/ReelMac_GuoDuoKit.bundle" "$APP/Contents/Resources/"
fi
if [ -d "$ROOT/Vendor/SparkleDist/Sparkle.framework" ]; then
    mkdir -p "$APP/Contents/Frameworks"
    cp -R "$ROOT/Vendor/SparkleDist/Sparkle.framework" "$APP/Contents/Frameworks/"
fi
chmod +x "$APP/Contents/MacOS/ReelMac"
codesign --force --deep --sign - "$APP"
echo "PACKED: $APP"
