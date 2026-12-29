#!/usr/bin/env bash
# 一条式内核发布准备：钉住上游 tag → 构建 Universal dylib → 双架构签名 manifest。
# 不自动 commit/push/发布；完成后人工检查并提交。
# 用法：scripts/release_core.sh <version> [notes]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="${LVGUO_CORE_REMOTE:-https://github.com/Amor5207/lvguo-core.git}"
PAGES_DIR="${REELMAC_PAGES_DIR:-$ROOT/pages}"
BASE_URL="${REELMAC_CORE_BASE_URL:-https://zlizpro.github.io/ReelMac}"
VERSION="${1:-}"
NOTES="${2:-${CORE_NOTES:-}}"

if [ -z "$VERSION" ]; then
  echo "用法: scripts/release_core.sh <version> [notes]" >&2
  exit 1
fi
if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "工作区不干净，请先提交或清理后再发布内核" >&2
  exit 1
fi
KEY="${REELMAC_CORE_SIGN_KEY:-$HOME/.config/reelmac/core_ed25519.pem}"
if [ ! -f "$KEY" ]; then
  echo "缺少内核签名私钥: $KEY" >&2
  exit 1
fi
PYTHON_BIN="${PYTHON_BIN:-python3}"
if ! "$PYTHON_BIN" -c 'import cryptography' >/dev/null 2>&1; then
  for candidate in /usr/bin/python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
    if [ -x "$candidate" ] && "$candidate" -c 'import cryptography' >/dev/null 2>&1; then
      PYTHON_BIN="$candidate"
      break
    fi
  done
fi
if ! "$PYTHON_BIN" -c 'import cryptography' >/dev/null 2>&1; then
  echo "缺少 Python cryptography 依赖，无法签名核心清单" >&2
  exit 1
fi

TAG="core-v${VERSION}"
COMMIT="$(git ls-remote --tags "$UPSTREAM" "refs/tags/${TAG}" "refs/tags/${TAG}^{}" \
  | awk '{ if ($2 ~ /\^\{\}$/) p=$1; else d=$1 } END { print (p!="" ? p : d) }')"
if [ -z "$COMMIT" ]; then
  echo "找不到上游 tag ${TAG}" >&2
  exit 1
fi
printf '%s\n' "$COMMIT" > "$ROOT/core/LVGUO_CORE_COMMIT"
"$ROOT/scripts/build_core.sh"

DYLIB="$ROOT/Vendor/liblvguo_core.dylib"
if [ ! -f "$DYLIB" ]; then
  echo "构建产物不存在: $DYLIB" >&2
  exit 1
fi
for target in macos-aarch64 macos-x86_64; do
  mkdir -p "$PAGES_DIR/core-v${VERSION}/${target}"
  cp "$DYLIB" "$PAGES_DIR/core-v${VERSION}/${target}/liblvguo_core.dylib"
done

NOTES="${NOTES:-ReelMac core ${VERSION}}"
"$PYTHON_BIN" "$ROOT/scripts/sign_core_manifest.py" \
  --version "$VERSION" \
  --base-url "$BASE_URL" \
  --arm64 "$PAGES_DIR/core-v${VERSION}/macos-aarch64/liblvguo_core.dylib" \
  --x64 "$PAGES_DIR/core-v${VERSION}/macos-x86_64/liblvguo_core.dylib" \
  --notes "$NOTES" \
  --out "$PAGES_DIR/core-manifest.json"

"$PYTHON_BIN" - "$PAGES_DIR/core-manifest.json" "$VERSION" <<'PY'
import json, sys
path, version = sys.argv[1], sys.argv[2]
m = json.load(open(path))
assert m["version"] == version, m.get("version")
for target in ("macos-aarch64", "macos-x86_64"):
    art = m["artifacts"][target]
    assert art["sha256"] and art["size"] > 0 and len(art["sig"]) > 20, target
print(f"✅ 已自验签名清单: {path} ({', '.join(sorted(m['artifacts']))})")
PY

cat <<EOF
下一步（需人工确认）：
  git add core/LVGUO_CORE_COMMIT Vendor/liblvguo_core.dylib pages/core-v${VERSION} pages/core-manifest.json
  git commit -m "release: core ${VERSION}"
  git push
EOF
