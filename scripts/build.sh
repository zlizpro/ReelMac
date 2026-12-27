#!/usr/bin/env bash
# 构建 GuoDuoMac。
#
# 注意：本机 CommandLineTools 自带 Swift 6.4.4 + MacOSX27.3.sdk，
# 该 SDK 的 SwiftUI 把 @State 等属性包装器改成依赖外部宏 SwiftUIMacros，
# 而 CommandLineTools 未附带该宏插件。MacOSX26.5.sdk 仍使用传统
# propertyWrapper 实现，因此固定用 26.5 SDK 构建，@State/@StateObject 可正常使用。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
cd "$ROOT"
swift build --disable-sandbox "$@"
