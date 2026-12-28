#!/usr/bin/env bash
# 打包可安装的 ReelMac.app（本地开发用 ad-hoc 签名）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build.sh" --universal -c release
APP="$ROOT/dist/ReelMac.app"
BIN_DIR="$ROOT/.build/release"
if [ -f "$ROOT/.build-universal/out/Products/Release/ReelMac" ]; then
    BIN_DIR="$ROOT/.build-universal/out/Products/Release"
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ReelMac" "$APP/Contents/MacOS/ReelMac"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
for lproj in "$ROOT"/Resources/*.lproj; do
    [ -d "$lproj" ] || continue
    mkdir -p "$APP/Contents/Resources/$(basename "$lproj")"
    cp "$lproj"/* "$APP/Contents/Resources/$(basename "$lproj")/"
done
cp "$ROOT/Sources/GuoDuoKit/Resources/companion.html" "$APP/Contents/Resources/companion.html"
cp -R "$ROOT/Sources/GuoDuoKit/Resources/emoji" "$APP/Contents/Resources/emoji"
cp "$ROOT/Sources/GuoDuoKit/Resources/source-policy.json" "$APP/Contents/Resources/source-policy.json"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/NOTICE" "$APP/Contents/Resources/NOTICE"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/app-icon.png" "$APP/Contents/Resources/app-icon.png"
if [ -d "$BIN_DIR/ReelMac_GuoDuoKit.bundle" ]; then
    cp -R "$BIN_DIR/ReelMac_GuoDuoKit.bundle" "$APP/Contents/Resources/"
elif [ -d "$ROOT/.build/release/ReelMac_GuoDuoKit.bundle" ]; then
    cp -R "$ROOT/.build/release/ReelMac_GuoDuoKit.bundle" "$APP/Contents/Resources/"
fi
if [ -d "$ROOT/Vendor/SparkleDist/Sparkle.framework" ]; then
    mkdir -p "$APP/Contents/Frameworks"
    cp -R "$ROOT/Vendor/SparkleDist/Sparkle.framework" "$APP/Contents/Frameworks/"
fi
# 内置基线 core dylib（热更库在 <dataDir>/core_hot/ 运行时由 CoreClient 加载）
mkdir -p "$APP/Contents/Frameworks"
cp "$ROOT/Vendor/liblvguo_core.dylib" "$APP/Contents/Frameworks/liblvguo_core.dylib"
chmod +x "$APP/Contents/MacOS/ReelMac"
codesign --force --deep --options runtime --entitlements "$ROOT/Resources/ReelMac.entitlements" --sign - "$APP"
echo "PACKED: $APP"
