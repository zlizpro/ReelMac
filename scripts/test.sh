#!/usr/bin/env bash
# 运行单元测试（与 build.sh 相同的 SDK 选择规则）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
             /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; break; fi
  done
fi
cd "$ROOT"
SWIFT_BIN="$(command -v swift)"
if [ -x /Library/Developer/CommandLineTools/usr/bin/swift ]; then
  SWIFT_BIN=/Library/Developer/CommandLineTools/usr/bin/swift
fi
exec "$SWIFT_BIN" test --disable-sandbox "$@"
