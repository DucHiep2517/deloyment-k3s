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

.PHONY: help preflight registry cluster down push-image

help:
	@sed -n '1,6p' Makefile

# Dừng sớm, trước khi tạo gì, nếu ENV không hỗ trợ hoặc cổng của cluster đang bị chiếm
# (thường do dev-cluster đang chạy). Bỏ qua kiểm tra cổng khi chính cluster "local" đang chạy.
preflight:
	@if [ "$(ENV)" != "local" ]; then \
	  echo "Lỗi: giai đoạn 1 chỉ hỗ trợ ENV=local (đang là ENV=$(ENV))." >&2; exit 1; \
	fi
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

registry:
	@if ! docker inspect $(REGISTRY_CONTAINER) >/dev/null 2>&1; then \
	  k3d registry create $(REGISTRY_NAME) --port $(REGISTRY_HOST_PORT) --volume $(REGISTRY_VOLUME):/var/lib/registry; \
	elif [ "$$(docker inspect -f '{{.State.Running}}' $(REGISTRY_CONTAINER))" != "true" ]; then \
	  docker start $(REGISTRY_CONTAINER) >/dev/null; \
	fi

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

# State của infra/envs/local chỉ mô tả cluster vừa xoá nên xoá theo.
# Không đụng registry, image và CA (infra/local-ca).
down:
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
