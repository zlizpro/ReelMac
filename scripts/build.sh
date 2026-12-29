#!/usr/bin/env bash
# 构建 ReelMac。
#
# 注意：本机 CommandLineTools 自带 Swift 6.4.4 + MacOSX27.3.sdk，
# 该 SDK 的 SwiftUI 把 @State 等属性包装器改成依赖外部宏 SwiftUIMacros，
# 而 CommandLineTools 未附带该宏插件。MacOSX26.5.sdk 仍使用传统
# propertyWrapper 实现，因此优先用 26.5 SDK 构建，@State/@StateObject 可正常使用；
# 没有该 SDK 时（如完整 Xcode 环境）使用默认 SDK，也可用 SDKROOT 显式覆盖。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
             /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; break; fi
  done
fi
cd "$ROOT"
# PATH 上的 swiftly swift 可能与 CommandLineTools SDK 不匹配，优先用同套 CommandLineTools swift
SWIFT_BIN="$(command -v swift)"
if [ -x /Library/Developer/CommandLineTools/usr/bin/swift ]; then
  SWIFT_BIN=/Library/Developer/CommandLineTools/usr/bin/swift
fi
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
  "$SWIFT_BIN" build --disable-sandbox --arch arm64 --arch x86_64 --scratch-path .build-universal ${ARGS[@]+"${ARGS[@]}"}
else
  "$SWIFT_BIN" build --disable-sandbox ${ARGS[@]+"${ARGS[@]}"}
fi
