#!/usr/bin/env bash
# Kiểm tra MỘT LẦN cho việc tách values theo môi trường (nhánh terraform-local):
# render values.yaml + values-local.yaml (+ global.imageRegistry) phải ra đúng như bản gốc ở BASE_REF
# (chỉ có values.yaml), ngoài tiền tố registry của image và label helm.sh/chart.
# Có thể xoá file này sau khi merge vào main.
# Chạy: bash tests/compare-with-base.sh [BASE_REF]   (mặc định 6edea8d)
set -uo pipefail

BASE_REF="${1:-6edea8d}"
REGISTRY="k3d-registry.localhost:5001"
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git archive "$BASE_REF" apps charts | tar -x -C "$tmp"

fail=0
for dir in apps/*/; do
  sys=$(basename "$dir")
  if [ ! -d "$tmp/apps/$sys" ]; then
    echo "SKIP $sys: không có ở $BASE_REF"
    continue
  fi

  helm dependency update "$tmp/apps/$sys" >/dev/null
  helm dependency update "apps/$sys" >/dev/null

  helm template "$sys" "$tmp/apps/$sys" -n "$sys" \
    | grep -v 'helm.sh/chart:' > "$tmp/$sys.base.yaml"

  if ! helm template "$sys" "apps/$sys" -n "$sys" \
      -f "apps/$sys/values.yaml" -f "apps/$sys/values-local.yaml" \
      --set "global.imageRegistry=$REGISTRY" > "$tmp/$sys.raw.yaml" 2>&1; then
    echo "FAIL $sys: helm template lỗi"
    cat "$tmp/$sys.raw.yaml"
    fail=1
    continue
  fi
  grep -v 'helm.sh/chart:' "$tmp/$sys.raw.yaml" \
    | sed "s#image: \"$REGISTRY/#image: \"#" > "$tmp/$sys.new.yaml"

  if diff -u "$tmp/$sys.base.yaml" "$tmp/$sys.new.yaml" > "$tmp/$sys.diff"; then
    echo "PASS $sys: giống $BASE_REF"
  else
    echo "FAIL $sys: khác $BASE_REF"
    cat "$tmp/$sys.diff"
    fail=1
  fi
done
exit $fail
