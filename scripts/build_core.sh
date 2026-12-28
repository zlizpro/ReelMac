#!/bin/bash
# 编译 GuoDuo 定制版 lvguo-core 为 macOS arm64 静态库并复制到 Vendor/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${LVGUO_CORE_SRC:-/tmp/lvguo-core-src}"
TV="${GUODUO_TV_SRC:-$ROOT/core}"
REV="$(cat "$TV/LVGUO_CORE_COMMIT")"
# 通用二进制：arm64 + x86_64（Intel Mac）。需要 `rustup target add x86_64-apple-darwin`
TARGETS="aarch64-apple-darwin x86_64-apple-darwin"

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
# macOS 27 dyld 要求 __LINKEDIT 字符串表 8 字节对齐；Xcode 27 链接器默认旧 LC_DYLD_INFO
# 格式会生成 4 字节对齐的字符串表导致 dlopen 失败（mis-aligned LINKEDIT string pool）。
# 强制 chained fixups 可规避。
OUTS=()
for TARGET in $TARGETS; do
  RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-fixup_chains" \
    RUSTC="$(rustup which rustc)" cargo build -p lvguo-core --release --target "$TARGET" --manifest-path "$SRC/Cargo.toml"
  OUTS+=("$SRC/target/$TARGET/release/liblvguo_core.dylib")
done
lipo -create "${OUTS[@]}" -output "$ROOT/Vendor/liblvguo_core.dylib"
echo "✅ 核心动态库已更新（arm64 + x86_64）: $ROOT/Vendor/liblvguo_core.dylib"
