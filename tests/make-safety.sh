#!/usr/bin/env bash
# Kiểm tra an toàn của Makefile và file trên máy (chạy được khi không có cluster):
#   1. make up với ENV không hỗ trợ dừng trước khi chạy Terraform
#   2. make down khi không kết nối được Docker không xoá state Terraform
#   3. file state Terraform (chứa private key của CA) chỉ chủ máy đọc được (600)
#   4. registry local chỉ mở trên 127.0.0.1, không mở ra mạng LAN
# Chạy: bash tests/make-safety.sh   (hoặc make test)
set -uo pipefail
cd "$(dirname "$0")/.."

fail=0
pass() { echo "PASS $1"; }
failed() { echo "FAIL $1"; fail=1; }

# 1. preflight chạy trước mọi bước khác
out=$(make up ENV=aws-dev 2>&1); rc=$?
if [ $rc -ne 0 ] && ! grep -qiE 'terraform|Apply complete' <<<"$out"; then
  pass "make up ENV=aws-dev dừng trước Terraform"
else
  failed "make up ENV=aws-dev (exit $rc) đã chạy Terraform hoặc không báo lỗi"
fi

# 2. make down khi Docker không chạy: phải báo lỗi và giữ state
state=infra/envs/local/terraform.tfstate
backup=$(mktemp)
created_dummy=0
if [ -f "$state" ]; then cp -p "$state" "$backup"; else echo '{}' > "$state"; created_dummy=1; fi
DOCKER_HOST=unix:///nonexistent/docker.sock make down >/dev/null 2>&1; rc=$?
if [ $rc -ne 0 ] && [ -f "$state" ]; then
  pass "make down khi Docker không chạy: báo lỗi, giữ state"
else
  failed "make down khi Docker không chạy (exit $rc) đã xoá state hoặc không báo lỗi"
fi
if [ $created_dummy -eq 1 ]; then rm -f "$state"; elif [ ! -f "$state" ]; then cp -p "$backup" "$state"; fi
rm -f "$backup"

# 3. quyền file state
bad=$(find infra -name 'terraform.tfstate*' -not -path '*/.terraform/*' -not -perm 600 2>/dev/null)
if [ -z "$bad" ]; then
  pass "file state Terraform có quyền 600"
else
  failed "file state Terraform không phải 600: $(echo $bad)"
fi

# 4. registry chỉ mở trên localhost
if docker inspect k3d-registry.localhost >/dev/null 2>&1; then
  ports=$(docker port k3d-registry.localhost 2>/dev/null)
  if grep -q '127.0.0.1:5001' <<<"$ports" && ! grep -qE '0\.0\.0\.0|\[::\]' <<<"$ports"; then
    pass "registry chỉ mở trên 127.0.0.1:5001"
  else
    failed "registry mở ra ngoài localhost: $ports"
  fi
else
  echo "SKIP registry chưa được tạo"
fi

exit $fail
