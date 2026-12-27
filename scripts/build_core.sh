#!/bin/bash
# 编译 GuoDuo 定制版 lvguo-core 为 macOS arm64 静态库并复制到 Vendor/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${LVGUO_CORE_SRC:-/tmp/lvguo-core-src}"
TV="${GUODUO_TV_SRC:-$ROOT/core}"
REV="$(cat "$TV/LVGUO_CORE_COMMIT")"
TARGET="aarch64-apple-darwin"

if [[ ! -d "$SRC/.git" ]]; then
  git clone -q https://github.com/Amor5207/lvguo-core.git "$SRC"
fi
git -C "$SRC" fetch -q --all --tags --force
git -C "$SRC" checkout -q -f "$REV"
git -C "$SRC" clean -fdq core/src

for p in "$TV"/patches/*.patch; do
  [[ -f "$p" ]] && git -C "$SRC" apply "$p"
done

# 本机 /opt/homebrew/bin/rustc 因 Homebrew llvm 与 z3 版本不匹配无法启动，
# 改用 rustup 自带 rustc（cargo 仍用 Homebrew 版本）。
RUSTC="$(rustup which rustc)" cargo build -p lvguo-core --release --target "$TARGET" --manifest-path "$SRC/Cargo.toml"
cp "$SRC/target/$TARGET/release/liblvguo_core.a" "$ROOT/Vendor/liblvguo_core.a"
echo "✅ 核心静态库已更新: $ROOT/Vendor/liblvguo_core.a"
