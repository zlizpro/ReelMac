#!/usr/bin/env bash
# 构建 ReelMac。
#
# 注意：本机 CommandLineTools 自带 Swift 6.4.4 + MacOSX27.3.sdk，
# 该 SDK 的 SwiftUI 把 @State 等属性包装器改成依赖外部宏 SwiftUIMacros，
# 而 CommandLineTools 未附带该宏插件。MacOSX26.5.sdk 仍使用传统
# propertyWrapper 实现，因此固定用 26.5 SDK 构建，@State/@StateObject 可正常使用。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
cd "$ROOT"
# 默认 arm64；加 --universal 构建 arm64 + x86_64（输出到 .build-universal/out/Products/Release/）
UNIVERSAL=0
ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--universal" ]; then
    UNIVERSAL=1
  else
    ARGS+=("$arg")
  fi
done
if [ "$UNIVERSAL" = "1" ]; then
  swift build --disable-sandbox --arch arm64 --arch x86_64 --scratch-path .build-universal ${ARGS[@]+"${ARGS[@]}"}
else
  swift build --disable-sandbox ${ARGS[@]+"${ARGS[@]}"}
fi
