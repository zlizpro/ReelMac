#!/usr/bin/env bash
# 给 ReelMac.app 嵌入 Sparkle.framework、签名、打 DMG，并在具备 Developer ID 时提交 Apple 公证。
#
# 本地开发（ad-hoc）：
#   ./scripts/sign_and_notarize.sh
# 正式发布：
#   xcrun notarytool store-credentials "ReelMac-Notary" --apple-id ... --team-id ... --password ...
#   SPARKLE_FEED_URL="https://your.domain/reelmac/appcast.xml" \
#   GUODUO_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   ./scripts/sign_and_notarize.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${APP:-$ROOT/dist/ReelMac.app}"
SPARKLE_DIST="$ROOT/Vendor/SparkleDist"
ENTITLEMENTS="$ROOT/Resources/ReelMac.entitlements"
INFO="$APP/Contents/Info.plist"
RELEASE_DIR="${RELEASE_DIR:-$ROOT/dist/release}"

if [ ! -d "$APP" ]; then
    echo "ERROR: 找不到 $APP，请先运行 ./scripts/package_app.sh" >&2
    exit 1
fi

# 1. 注入正式更新源地址
if [ -n "${SPARKLE_FEED_URL:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :SUFeedURL $SPARKLE_FEED_URL" "$INFO"
    echo "SUFeedURL -> $SPARKLE_FEED_URL"
fi

# 2. 嵌入完整 Sparkle.framework（含 XPCServices / Updater.app / Autoupdate）
mkdir -p "$APP/Contents/Frameworks"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework"
cp -R "$SPARKLE_DIST/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
chmod -R u+w "$APP/Contents/Frameworks/Sparkle.framework"

# 3. 选择签名身份：Developer ID 优先，其次自签 ReelMac Signing，最后 ad-hoc
IDENTITY="${GUODUO_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi
if [ -z "$IDENTITY" ] && security find-identity -v -p codesigning | grep -q '"ReelMac Signing"'; then
    IDENTITY="ReelMac Signing"
fi
IS_DEVELOPER_ID=0
if [ -n "$IDENTITY" ]; then
    if [[ "$IDENTITY" == Developer\ ID\ Application:* ]]; then
        IS_DEVELOPER_ID=1
        SIGN_ARGS=(--sign "$IDENTITY" --options runtime --timestamp)
        echo "SIGN MODE: Developer ID -> $IDENTITY"
    else
        SIGN_ARGS=(--sign "$IDENTITY" --options runtime)
        echo "SIGN MODE: 自签 -> ${IDENTITY}（非公证；首次安装需右键打开）"
    fi
else
    SIGN_ARGS=(--sign - --options runtime)
    echo "SIGN MODE: ad-hoc（仅本地验证，无法公证/自动更新签名不稳定）"
fi

sign_item() {
    codesign --force "${SIGN_ARGS[@]}" "$1"
}

# 4. 从内到外签 Sparkle.framework 的所有嵌套代码
FW="$APP/Contents/Frameworks/Sparkle.framework"
while IFS= read -r -d '' item; do
    if [ -d "$item" ]; then
        case "$item" in
            *.xpc|*.app|*.framework) sign_item "$item" ;;
        esac
    elif [ -f "$item" ] && [ "$(basename "$item")" = "Autoupdate" ]; then
        sign_item "$item"
    fi
done < <(find "$FW" -depth -print0)
sign_item "$FW"

# 5. 签 app 主体（带 entitlements；不使用 --deep，避免覆盖嵌套签名）
codesign --force "${SIGN_ARGS[@]}" --entitlements "$ENTITLEMENTS" "$APP"

# 6. 校验签名完整性
codesign --verify --deep --strict --verbose=2 "$APP"
if [ "$IS_DEVELOPER_ID" = "1" ]; then
    spctl --assess --type execute --verbose=2 "$APP" || echo "WARN: spctl 评估未通过（可能尚未公证）"
fi

# 7. 打发布用 DMG
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO")"
mkdir -p "$RELEASE_DIR"
DMG="$RELEASE_DIR/ReelMac-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "幕客 $VERSION" -srcfolder "$APP" -ov -format UDZO "$DMG"
echo "DMG: $DMG (version=$VERSION build=$BUILD)"

# 8. Apple 公证（仅 Developer ID 签名可做）
if [ "$IS_DEVELOPER_ID" = "1" ]; then
    PROFILE="${NOTARY_PROFILE:-ReelMac-Notary}"
    echo "NOTARIZE: submitting $DMG with keychain profile $PROFILE ..."
    xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$DMG"
    echo "NOTARIZED: $DMG"
else
    echo "SKIP NOTARIZATION: 当前无 Developer ID Application 证书（首次安装需右键打开；Sparkle 更新包不受影响）"
    echo "  1) 导入 Developer ID Application 证书到登录钥匙串"
    echo "  2) xcrun notarytool store-credentials \"ReelMac-Notary\" --apple-id <id> --team-id <team> --password <app-specific-password>"
    echo "  3) 重跑本脚本（会自动优先使用 Developer ID）"
fi

echo "SIGNED APP: $APP"
