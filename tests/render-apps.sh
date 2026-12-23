#!/usr/bin/env bash
# Kiểm tra mọi hệ thống trong apps/ render được cho môi trường local:
#   - có values-local.yaml (thiếu file thì ApplicationSet không deploy hệ thống lên local)
#   - helm template chạy được với values.yaml + values-local.yaml + global.imageRegistry
#   - mọi image đều mang tiền tố registry local
# Chạy: bash tests/render-apps.sh   (hoặc make test)
set -uo pipefail

ENVIRONMENT="${ENVIRONMENT:-local}"
REGISTRY="${REGISTRY:-k3d-registry.localhost:5001}"
cd "$(dirname "$0")/.."

fail=0
for dir in apps/*/; do
  sys=$(basename "$dir")
  values_env="apps/$sys/values-$ENVIRONMENT.yaml"

  if [ ! -s "$values_env" ]; then
    echo "FAIL $sys: thiếu hoặc rỗng $values_env"
    fail=1
    continue
  fi

  helm dependency update "apps/$sys" >/dev/null || { echo "FAIL $sys: helm dependency update"; fail=1; continue; }

  if ! out=$(helm template "$sys" "apps/$sys" -n "$sys" \
      -f "apps/$sys/values.yaml" -f "$values_env" \
      --set "global.imageRegistry=$REGISTRY" 2>&1); then
    echo "FAIL $sys: helm template lỗi"
    echo "$out"
    fail=1
    continue
  fi

  bad=$(grep -E '^\s*image:' <<<"$out" | grep -v "image: \"$REGISTRY/" || true)
  if [ -n "$bad" ]; then
    echo "FAIL $sys: image không có tiền tố $REGISTRY/"
    echo "$bad"
    fail=1
    continue
  fi

  echo "PASS $sys"
done
exit $fail
