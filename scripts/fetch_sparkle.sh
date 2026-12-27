#!/usr/bin/env bash
# 下载 Sparkle 2.11.1 发行包到 Vendor/SparkleDist（大二进制不随仓库提交）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${SPARKLE_VERSION:-2.11.1}"
DEST="$ROOT/Vendor/SparkleDist"
ARCHIVE="$DEST/Sparkle-$VERSION.tar.xz"
mkdir -p "$DEST"
if [ ! -x "$DEST/bin/generate_appcast" ] || [ ! -d "$DEST/Sparkle.framework" ]; then
    curl -fSL --max-time 300 -o "$ARCHIVE" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
    tar -xJf "$ARCHIVE" -C "$DEST"
fi
echo "Sparkle $VERSION ready: $DEST"
