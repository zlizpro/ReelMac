#!/usr/bin/env bash
# 检查上游 lvguo-core 是否有新的 core-v* 版本（只报告，不构建/不发布）。
# 退出码：0 已是最新；2 有更新。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="${LVGUO_CORE_REMOTE:-https://github.com/Amor5207/lvguo-core.git}"
PIN="$(tr -d '[:space:]' < "$ROOT/core/LVGUO_CORE_COMMIT")"

REFS="$(git ls-remote --tags "$UPSTREAM" 'core-v*')"
TAGS="$(printf '%s\n' "$REFS" | awk '{ ref=$2; sub("^refs/tags/", "", ref); sub(/\^\{\}$/, "", ref); print ref }' | sort -uV)"

sha_for_tag() {
  local tag="$1"
  printf '%s\n' "$REFS" | awk -v tag="$tag" '
    {
      sha=$1; ref=$2;
      peeled = (ref ~ /\^\{\}$/);
      sub(/\^\{\}$/, "", ref);
      sub("refs/tags/", "", ref);
      if (ref == tag) { if (peeled) p = sha; else d = sha }
    }
    END { print (p != "" ? p : d) }'
}

LATEST_TAG="$(printf '%s\n' "$TAGS" | tail -1)"
if [ -z "$LATEST_TAG" ]; then
  echo "找不到上游 core-v* tag" >&2
  exit 1
fi
LATEST_COMMIT="$(sha_for_tag "$LATEST_TAG")"
PIN_TAG=""
for tag in $TAGS; do
  if [ "$(sha_for_tag "$tag")" = "$PIN" ]; then PIN_TAG="$tag"; break; fi
done

echo "pinned: $PIN (${PIN_TAG:-unknown tag})"
echo "latest: $LATEST_TAG ($LATEST_COMMIT)"
if [ "$LATEST_COMMIT" = "$PIN" ]; then
  echo "up to date"
  exit 0
fi
echo "new upstream core available: $LATEST_TAG"
exit 2
