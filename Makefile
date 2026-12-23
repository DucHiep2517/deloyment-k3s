# deloyment-k3s: dựng nền tảng local bằng một lệnh.
#   make up                  dựng (hoặc bật lại) toàn bộ: registry, CA, cluster k3d "local", Argo CD, app
#   make down                xoá cluster "local" (giữ registry, image và CA)
#   make push-image IMAGE=gateway-server:1.0.1   đưa image trong Docker Desktop vào registry local
# Chi tiết: docs/k3d-argocd-setup.md

SHELL := /bin/bash

# Giai đoạn 1 chỉ có môi trường local (k3d). Giai đoạn AWS thêm ENV=aws-dev.
ENV ?= local

CLUSTER := local
CONTEXT := k3d-$(CLUSTER)
PORTS := 8080 443 8443

# Registry tạo riêng (không theo cluster) nên xoá/dựng lại cluster không mất image.
# Từ máy push vào localhost:5001, trong cluster kéo về k3d-registry.localhost:5001
REGISTRY_NAME := registry.localhost
REGISTRY_CONTAINER := k3d-$(REGISTRY_NAME)
REGISTRY_HOST_PORT := 5001
REGISTRY_VOLUME := k3d-registry-data

.PHONY: help up preflight registry ca cluster platform down push-image test

# Các bước phải chạy đúng thứ tự, kể cả khi ai đó đặt MAKEFLAGS=-j
.NOTPARALLEL:

# State Terraform chứa private key của CA: tạo file mới với quyền 600, và siết lại quyền file cũ
PRIVATE_STATE = find $(1) -maxdepth 1 -name 'terraform.tfstate*' -exec chmod 600 {} +

TF_LOCAL := infra/envs/local
TF_CA := infra/local-ca

# Nhánh Argo CD đọc = default của biến repo_revision trong infra/envs/local/variables.tf
REPO_REVISION = $(shell awk '/variable "repo_revision"/{f=1} f && /default/{gsub(/"/,"",$$3); print $$3; exit}' $(TF_LOCAL)/variables.tf)

help:
	@sed -n '1,6p' Makefile

# Dựng (hoặc bật lại) toàn bộ. Chạy lại an toàn: Terraform chỉ áp dụng phần thay đổi.
# preflight chạy đầu tiên: lỗi thì dừng trước khi tạo bất cứ thứ gì.
up: preflight registry ca cluster platform

# Dừng sớm, trước khi tạo gì, nếu ENV không hỗ trợ hoặc cổng của cluster đang bị chiếm
# (thường do dev-cluster đang chạy). Bỏ qua kiểm tra cổng khi chính cluster "local" đang chạy.
preflight:
	@if [ "$(ENV)" != "local" ]; then \
	  echo "Lỗi: giai đoạn 1 chỉ hỗ trợ ENV=local (đang là ENV=$(ENV))." >&2; exit 1; \
	fi
	@docker info >/dev/null 2>&1 || { echo "Lỗi: không kết nối được Docker. Mở Docker Desktop (open -a Docker) rồi chạy lại." >&2; exit 1; }
	@if [ -z "$$(docker ps -q --filter 'name=^k3d-$(CLUSTER)-serverlb$$')" ]; then \
	  busy=""; \
	  for p in $(PORTS); do \
	    if lsof -nP -iTCP:$$p -sTCP:LISTEN >/dev/null 2>&1; then busy="$$busy $$p"; fi; \
	  done; \
	  if [ -n "$$busy" ]; then \
	    echo "Lỗi: cổng$$busy trên máy đang bị chiếm, cluster $(CLUSTER) cần các cổng $(PORTS)." >&2; \
	    echo "Nếu là dev-cluster: k3d cluster stop dev-cluster. Xem tiến trình: lsof -nP -iTCP:<cổng> -sTCP:LISTEN" >&2; \
	    exit 1; \
	  fi; \
	fi

# Registry chỉ mở trên 127.0.0.1 (không cho máy khác trong mạng LAN push image).
# Cluster kéo image qua mạng Docker nội bộ nên không bị ảnh hưởng.
registry:
	@if ! docker inspect $(REGISTRY_CONTAINER) >/dev/null 2>&1; then \
	  k3d registry create $(REGISTRY_NAME) --port 127.0.0.1:$(REGISTRY_HOST_PORT) --volume $(REGISTRY_VOLUME):/var/lib/registry; \
	elif [ "$$(docker inspect -f '{{.State.Running}}' $(REGISTRY_CONTAINER))" != "true" ]; then \
	  docker start $(REGISTRY_CONTAINER) >/dev/null; \
	fi
	@if docker port $(REGISTRY_CONTAINER) | grep -qv '127.0.0.1:'; then \
	  echo "Cảnh báo: registry đang mở ra ngoài localhost ($$(docker port $(REGISTRY_CONTAINER) | tr '\n' ' '))." >&2; \
	  echo "  Tạo lại (image giữ trong volume $(REGISTRY_VOLUME)): make down && k3d registry delete $(REGISTRY_CONTAINER) && make up" >&2; \
	fi

# CA local: lần đầu tạo, các lần sau không đổi gì
ca:
	terraform -chdir=$(TF_CA) init -input=false >/dev/null
	umask 077 && terraform -chdir=$(TF_CA) apply -auto-approve -input=false
	@$(call PRIVATE_STATE,$(TF_CA))

# Chưa có cluster thì tạo từ k3d/cluster.yaml; có mà đang dừng thì bật lại.
# Khi bật lại, agent có thể bị đổi IP và tự restart vài lần, kéo theo loadbalancer restart:
# k3d cluster start báo lỗi dù vài giây sau cluster tự ổn. Vì vậy không dừng ở lỗi đó,
# mà chờ API trả lời và mọi node Ready (bước kiểm tra thật).
cluster: preflight registry
	@if ! k3d cluster get $(CLUSTER) >/dev/null 2>&1; then \
	  k3d cluster create --config k3d/cluster.yaml; \
	elif [ -z "$$(docker ps -q --filter 'name=^k3d-$(CLUSTER)-server-0$$')" ]; then \
	  k3d cluster start $(CLUSTER) || \
	    echo "Cảnh báo: k3d cluster start báo lỗi (thường do agent/loadbalancer đang restart), chờ cluster ổn định..." >&2; \
	fi
	@for i in $$(seq 1 60); do \
	  kubectl --context $(CONTEXT) get nodes >/dev/null 2>&1 && break; sleep 3; \
	done
	kubectl --context $(CONTEXT) wait --for=condition=Ready nodes --all --timeout=180s

# Argo CD đọc GitHub, không đọc máy: commit chưa push (hoặc thay đổi chưa commit) sẽ không lên cluster.
platform:
	@rev="$(REPO_REVISION)"; head=$$(git rev-parse HEAD); \
	remote=$$(git ls-remote origin "refs/heads/$$rev" 2>/dev/null | cut -f1); \
	if [ "$$remote" != "$$head" ]; then \
	  echo "Cảnh báo: commit hiện tại ($$(git rev-parse --short HEAD)) chưa có trên origin/$$rev." >&2; \
	  echo "  Argo CD đọc GitHub nên cluster sẽ chạy bản đang có trên origin/$$rev. Push rồi chạy lại nếu cần." >&2; \
	fi; \
	if [ -n "$$(git status --porcelain -- apps platform charts)" ]; then \
	  echo "Cảnh báo: apps/, platform/ hoặc charts/ có thay đổi chưa commit, Argo CD sẽ không thấy." >&2; \
	fi
	terraform -chdir=$(TF_LOCAL) init -input=false >/dev/null
	umask 077 && terraform -chdir=$(TF_LOCAL) apply -auto-approve -input=false
	@$(call PRIVATE_STATE,$(TF_LOCAL))
	@echo
	@echo "Argo CD: $$(terraform -chdir=$(TF_LOCAL) output -raw argocd_url)  (user admin)"
	@echo "Mật khẩu: kubectl --context $(CONTEXT) -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo"
	@echo "Cert CA: $$(terraform -chdir=$(TF_LOCAL) output -raw ca_cert_file)"

# State của infra/envs/local chỉ mô tả cluster vừa xoá nên xoá theo.
# Không đụng registry, image và CA (infra/local-ca).
# Không kết nối được Docker thì dừng: không biết cluster còn hay không, xoá state lúc này sẽ lệch với cluster.
down:
	@docker info >/dev/null 2>&1 || { echo "Lỗi: không kết nối được Docker, không xoá gì. Mở Docker Desktop rồi chạy lại." >&2; exit 1; }
	@if k3d cluster get $(CLUSTER) >/dev/null 2>&1; then \
	  k3d cluster delete $(CLUSTER); \
	else \
	  echo "Không có cluster $(CLUSTER), bỏ qua."; \
	fi
	rm -f infra/envs/local/terraform.tfstate infra/envs/local/terraform.tfstate.backup

push-image: registry
	@if [ -z "$(IMAGE)" ]; then \
	  echo "Cách dùng: make push-image IMAGE=<tên>:<tag>, ví dụ IMAGE=gateway-server:1.0.1" >&2; exit 1; \
	fi
	docker tag $(IMAGE) localhost:$(REGISTRY_HOST_PORT)/$(IMAGE)
	docker push localhost:$(REGISTRY_HOST_PORT)/$(IMAGE)

# Kiểm tra không cần cluster: format, terraform test (provider giả lập), render chart
test:
	terraform fmt -check -recursive infra
	terraform -chdir=$(TF_CA) init -input=false >/dev/null
	terraform -chdir=$(TF_CA) test
	terraform -chdir=infra/modules/platform init -input=false -backend=false >/dev/null
	terraform -chdir=infra/modules/platform test
	bash tests/render-apps.sh
	bash tests/render-platform.sh
	bash tests/make-safety.sh
