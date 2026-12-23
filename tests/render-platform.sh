#!/usr/bin/env bash
# Kiểm tra platform/nginx-ingress render ra đúng như Application nginx-ingress cũ
# (argocd/nginx-ingress-application.yaml ở commit 6edea8d: chart nginx-ingress 2.8.0, IngressClass nginx
# mặc định, Service LoadBalancer), ngoài label helm.sh/chart và comment "# Source:".
# Chạy: bash tests/render-platform.sh   (hoặc make test)
set -uo pipefail
cd "$(dirname "$0")/.."

CHART_DIR=platform/nginx-ingress
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ ! -f "$CHART_DIR/Chart.yaml" ]; then
  echo "FAIL nginx-ingress: chưa có $CHART_DIR"
  exit 1
fi

helm template nginx-ingress nginx-ingress \
  --repo https://helm.nginx.com/stable --version 2.8.0 \
  -n nginx-ingress --include-crds \
  --set controller.ingressClass.name=nginx \
  --set controller.ingressClass.setAsDefaultIngress=true \
  --set controller.service.type=LoadBalancer \
  | grep -vE 'helm.sh/chart:|^# Source:' > "$tmp/base.yaml" || { echo "FAIL nginx-ingress: render chart gốc lỗi"; exit 1; }

helm dependency update "$CHART_DIR" >/dev/null || { echo "FAIL nginx-ingress: helm dependency update"; exit 1; }
helm template nginx-ingress "$CHART_DIR" -n nginx-ingress --include-crds \
  -f "$CHART_DIR/values.yaml" -f "$CHART_DIR/values-local.yaml" \
  | grep -vE 'helm.sh/chart:|^# Source:' > "$tmp/new.yaml" || { echo "FAIL nginx-ingress: render platform/nginx-ingress lỗi"; exit 1; }

fail=0
if ! diff -u "$tmp/base.yaml" "$tmp/new.yaml" > "$tmp/diff"; then
  echo "FAIL nginx-ingress: khác Application cũ"
  head -60 "$tmp/diff"
  fail=1
fi
grep -q 'name: nginx-ingress-controller$' "$tmp/new.yaml" || { echo "FAIL nginx-ingress: thiếu nginx-ingress-controller"; fail=1; }
grep -q 'ingressclass.kubernetes.io/is-default-class: "true"' "$tmp/new.yaml" || { echo "FAIL nginx-ingress: IngressClass không phải mặc định"; fail=1; }
[ $fail -eq 0 ] && echo "PASS nginx-ingress: giống Application cũ"
exit $fail
