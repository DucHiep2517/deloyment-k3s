# Nền tảng local bằng Terraform + Argo CD — Kế hoạch triển khai

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `make up` dựng từ đầu cluster k3d `local`, registry image, CA local, Argo CD và toàn bộ `platform/` + `apps/` qua GitOps Bridge.

**Architecture:** Lớp 1 (k3d config + registry) tạo cluster. Lớp 2 là Terraform: root `infra/local-ca` (CA, state riêng) và root `infra/envs/local` gọi module `infra/modules/platform` (Argo CD, Secret TLS, Secret cluster mang label/annotation, ApplicationSet). Argo CD đọc GitHub và deploy mọi thư mục `platform/*`, `apps/*` có `values-<environment>.yaml`.

**Tech Stack:** k3d v5.9.0 (k3s v1.35.5-k3s1), Terraform v1.17.3, provider `hashicorp/helm ~> 3.3`, `hashicorp/kubernetes ~> 3.6`, `hashicorp/tls ~> 4.4`, `hashicorp/local ~> 2.9`, chart `argo-cd` 10.11.7 (Argo CD v3.5.7), `argocd-apps` 2.0.10, `nginx-ingress` 2.8.0, Helm 3, GNU Make.

**Spec:** `docs/superpowers/specs/2026-12-23-terraform-local-platform-design.md`

## Global Constraints

- Nhánh làm việc: `terraform-local`. Mốc gốc để so sánh render: commit `6edea8d`.
- Cluster k3d tên `local`, kubectl context `k3d-local`. Không sửa, không xoá `dev-cluster`.
- Cổng máy: `8080→80`, `443→443`, `8443→443` (loadbalancer). Registry: `k3d registry create registry.localhost --port 5001` → container `k3d-registry.localhost`; push từ máy vào `localhost:5001/<image>:<tag>`; trong cluster dùng `k3d-registry.localhost:5001/<image>:<tag>`. Volume `k3d-registry-data:/var/lib/registry`.
- `image_registry` = `k3d-registry.localhost:5001`. `repo_url` = `https://github.com/DucHiep2517/deloyment-k3s.git`. `repo_revision` = `terraform-local`. `environment` = `local`. `argocd_host` = `argocd.localhost`.
- Secret TLS: `argocd.localhost` → `argocd/argocd-ingress-tls`; `gateway.localhost` → `v3m/gateway-tls`. Không dùng tên `argocd-server-tls`.
- Cert lá: 825 ngày = `19800` giờ. CA: 10 năm = `87600` giờ.
- Helm release Argo CD tên `argocd`, namespace `argocd` (Service phải là `argocd-server`).
- Annotation Secret cluster: `repo_url`, `repo_revision`, `image_registry`; label `environment`, `argocd.argoproj.io/secret-type: cluster`; tên Secret `in-cluster`; server `https://kubernetes.default.svc`.
- Không commit: `.terraform/`, `*.tfstate`, `*.tfstate.*`, `.terraform.tfstate.lock.info`, `infra/local-ca/.local/`, `platform/*/charts/`, `platform/*/Chart.lock`. Có commit: `.terraform.lock.hcl`.
- Tài liệu, comment trong YAML/HCL/Makefile viết tiếng Việt như phần còn lại của repo. Commit message: một câu tiếng Anh dạng mệnh lệnh (theo lịch sử repo), kết thúc bằng dòng `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Người dùng đã cho phép push (23/12/2026): push nhánh `terraform-local` khi Argo CD cần đọc, và cuối cùng merge + push toàn bộ lên `main`.
- `dev-cluster` bị đóng băng ở tag `dev-cluster-last` (= `6edea8d`) trước khi bất cứ thay đổi nào của nhánh lên `main` (Task 0).

## Review Focus

1. `make up` khi `dev-cluster` đang chạy hoặc cổng 8080/443/8443 bị chiếm → phải dừng **trước khi** tạo gì, kèm thông báo chỉ cách `k3d cluster stop dev-cluster` (test: Task 1 Step 6).
2. `make up` khi cluster `local` đã có nhưng đang dừng (sau khi tắt Docker) → phải `start` lại, không lỗi "cluster exists" (test: Task 1 Step 7).
3. `make down && make up` → CA giữ nguyên (cùng fingerprint), image vẫn còn trong registry (test: Task 6 Step 10).
4. `make down` khi không có cluster → thoát 0, không lỗi (test: Task 1 Step 8).
5. Commit local chưa push lên `origin/terraform-local` → Argo CD vẫn chạy bản cũ mà không báo gì; `make up` phải in cảnh báo (test: Task 6 Step 5).

---

### Task 0: Đóng băng `dev-cluster` ở tag `dev-cluster-last`

**Files:** không đổi file nào trong repo (chỉ tag Git + tài nguyên trong `dev-cluster`).

- [ ] **Step 1: Gắn tag và push**

Run: `git tag dev-cluster-last 6edea8d && git push origin dev-cluster-last`

- [ ] **Step 2: Bật `dev-cluster`**

Run: `k3d cluster start dev-cluster && kubectl --context k3d-dev-cluster wait --for=condition=Ready nodes --all --timeout=180s`
Agent crash-loop với `failed to find interface with specified node ip` → `docker stop` hai agent, rồi `docker start` lần lượt `k3d-dev-cluster-agent-0`, `k3d-dev-cluster-agent-1`.

- [ ] **Step 3: Trỏ ApplicationSet vào tag**

Run: `git show dev-cluster-last:argocd/apps-appset.yaml | sed -e 's/revision: main/revision: dev-cluster-last/' -e 's/targetRevision: main/targetRevision: dev-cluster-last/' | kubectl --context k3d-dev-cluster apply -f -`

- [ ] **Step 4: Kiểm tra**

Run: `kubectl --context k3d-dev-cluster -n argocd get applications -o custom-columns=NAME:.metadata.name,REV:.spec.source.targetRevision,SYNC:.status.sync.status,HEALTH:.status.health.status`
Expected: `hr-backend`, `questlab`, `v3m` có `REV` = `dev-cluster-last`, Synced (health như trước khi đóng băng); `nginx-ingress` không đổi.

- [ ] **Step 5: Tắt `dev-cluster`**

Run: `k3d cluster stop dev-cluster`

---

### Task 1: Cluster k3d `local`, registry và khung Makefile

**Files:**
- Create: `k3d/cluster.yaml`
- Create: `Makefile`
- Modify: `.gitignore`

**Interfaces:**
- Produces: các target `make preflight`, `make registry`, `make cluster`, `make down`, `make push-image IMAGE=<tên>:<tag>`; biến Make `ENV ?= local`, `CLUSTER := local`, `REGISTRY_HOST_PORT := 5001`. Task 6 thêm `ca`, `platform`, `up`, `test`.

- [ ] **Step 1: Viết `k3d/cluster.yaml`**

```yaml
apiVersion: k3d.io/v1alpha5
kind: Simple
metadata:
  name: local
servers: 1
agents: 2
image: rancher/k3s:v1.35.5-k3s1
ports:
  - port: 8080:80
    nodeFilters: [loadbalancer]
  - port: 443:443
    nodeFilters: [loadbalancer]
  - port: 8443:443
    nodeFilters: [loadbalancer]
registries:
  use:
    - k3d-registry.localhost:5001
options:
  k3s:
    extraArgs:
      - arg: --disable=traefik
        nodeFilters: [server:*]
```

- [ ] **Step 2: Viết `Makefile` với các target ở Interfaces**

  - `preflight`: nếu container `k3d-local-serverlb` không chạy mà một trong các cổng 8080/443/8443 đang có tiến trình LISTEN (`lsof -nP -iTCP:<port> -sTCP:LISTEN`) → in cổng bị chiếm + gợi ý `k3d cluster stop dev-cluster`, thoát 1. Nếu `ENV` khác `local` → báo "chỉ hỗ trợ ENV=local ở giai đoạn 1", thoát 1.
  - `registry`: tạo registry theo Global Constraints nếu `k3d registry list` chưa có `k3d-registry.localhost`.
  - `cluster` (phụ thuộc `preflight registry`): chưa có cluster → `k3d cluster create --config k3d/cluster.yaml`; có mà đang dừng → `k3d cluster start local`; sau đó `kubectl --context k3d-local wait --for=condition=Ready nodes --all --timeout=180s`.
  - `down`: `k3d cluster delete local` (bỏ qua nếu không có), xoá `infra/envs/local/terraform.tfstate*`. Không đụng registry, `infra/local-ca`.
  - `push-image`: bắt buộc có `IMAGE`; `docker tag $(IMAGE) localhost:5001/$(IMAGE)` rồi `docker push`.

- [ ] **Step 3: Thêm vào `.gitignore` các mục "Không commit" trong Global Constraints**

- [ ] **Step 4: Dựng cluster**

Run: `make cluster && kubectl --context k3d-local get nodes && kubectl --context k3d-local -n kube-system get pods | grep -c traefik`
Expected: 3 node `Ready`; số dòng traefik là `0`.

- [ ] **Step 5: Kiểm tra cluster kéo được image từ registry**

Run:
```bash
make push-image IMAGE=gateway-server:1.0.1
kubectl --context k3d-local run regtest --image=k3d-registry.localhost:5001/gateway-server:1.0.1 --restart=Never
kubectl --context k3d-local wait --for=jsonpath='{.status.containerStatuses[0].imageID}' pod/regtest --timeout=120s
kubectl --context k3d-local get pod regtest -o jsonpath='{.status.containerStatuses[0].imageID}'; echo
kubectl --context k3d-local delete pod regtest
```
Expected: in ra `imageID` có `k3d-registry.localhost:5001/gateway-server@sha256:` (pod có thể crash vì thiếu DB, không sao).

- [ ] **Step 6: Review Focus #1 — cổng bị chiếm**

Run: `k3d cluster stop local; python3 -m http.server 8443 >/dev/null 2>&1 & PID=$!; sleep 1; make preflight; echo "exit=$?"; kill $PID`
Expected: thông báo nêu cổng `8443` và `k3d cluster stop dev-cluster`; `exit=2` (make trả 2 khi target lỗi).

- [ ] **Step 7: Review Focus #2 — cluster đang dừng**

Run: `make cluster` (cluster đang dừng từ Step 6)
Expected: `k3d cluster start local` chạy, 3 node `Ready`. Nếu agent crash-loop với `failed to find interface with specified node ip`: dừng hai agent, `docker start` lần lượt agent-0 rồi agent-1 (ghi vào doc ở Task 7).

- [ ] **Step 8: Review Focus #4 — `make down` idempotent**

Run: `make down && make down; echo "exit=$?"`
Expected: `exit=0`; `k3d registry list` vẫn còn `k3d-registry.localhost`; `curl -s localhost:5001/v2/_catalog` vẫn có `gateway-server`.

- [ ] **Step 9: Commit**

```bash
git add k3d/cluster.yaml Makefile .gitignore
git commit -m "Create the local k3d cluster and image registry from a config file"
```

---

### Task 2: Registry dùng chung trong chart và tách values theo môi trường

**Files:**
- Modify: `charts/spring-service/templates/_helpers.tpl`, `charts/spring-service/templates/deployment.yaml:27`, `charts/spring-service/Chart.yaml` (version `0.6.0`), `charts/spring-service/values.yaml` (ghi chú `global.imageRegistry`)
- Modify: `apps/v3m/values.yaml`, `apps/hr-backend/values.yaml`, `apps/questlab/values.yaml`
- Create: `apps/v3m/values-local.yaml`, `apps/hr-backend/values-local.yaml`, `apps/questlab/values-local.yaml`
- Create: `tests/render-apps.sh`, `tests/compare-with-base.sh`

**Interfaces:**
- Produces: helper `spring-service.image` trả `[<global.imageRegistry>/]<repository>:<tag|appVersion>`; quy ước mỗi `apps/<hệ thống>/values-local.yaml` tồn tại và không rỗng. Task 5 truyền `global.imageRegistry` qua ApplicationSet.

- [ ] **Step 1: Viết `tests/render-apps.sh`**

Với mỗi thư mục `apps/*/`: thiếu `values-local.yaml` → FAIL; `helm dependency build` rồi `helm template <sys> apps/<sys> -n <sys> -f values.yaml -f values-local.yaml --set global.imageRegistry=k3d-registry.localhost:5001`; mọi dòng `image:` phải bắt đầu bằng `"k3d-registry.localhost:5001/`. Thoát 1 nếu có FAIL.

- [ ] **Step 2: Viết `tests/compare-with-base.sh [BASE_REF=6edea8d]`**

Bung `git archive $BASE_REF apps charts` vào thư mục tạm. Mỗi hệ thống: render bản gốc (chỉ `values.yaml`) và bản mới (như Step 1). Bỏ dòng `helm.sh/chart:`, bỏ tiền tố `k3d-registry.localhost:5001/` ở bản mới, `diff -u` hai bản. Có khác biệt → in diff, thoát 1. Đây là kiểm tra một lần cho việc tách values; ghi chú trong file rằng xoá được sau khi merge.

- [ ] **Step 3: Chạy cả hai, xác nhận FAIL**

Run: `bash tests/render-apps.sh; bash tests/compare-with-base.sh`
Expected: `render-apps.sh` FAIL vì thiếu `values-local.yaml`.

- [ ] **Step 4: Thêm helper `spring-service.image` và dùng trong `deployment.yaml`**

Dùng `(.Values.global).imageRegistry` để không lỗi khi không có `global`. Giữ nguyên thông báo `required` cho `image.repository`. Tăng `version` chart lên `0.6.0`.

- [ ] **Step 5: Tách values**

  - `v3m`: `gateway-server.ingress.enabled: true` giữ trong `values.yaml`; `host`, `tls`, `annotations` sang `values-local.yaml`.
  - `hr-backend`: `values.yaml` đặt `hr-be.env: []` (kèm comment: bỏ `JAVA_TOOL_OPTIONS` mặc định, env theo môi trường nằm ở `values-<môi trường>.yaml`); `ASPNETCORE_ENVIRONMENT=Development` và `ingress.host` sang `values-local.yaml`; `ingress.enabled: true` giữ lại.
  - `questlab`: `ingress.host` sang `values-local.yaml`; `ingress.enabled: true` giữ lại.
  - Comment đầu mỗi `values-local.yaml`: file này vừa chứa cấu hình riêng của local vừa là "vé" để hệ thống được deploy lên môi trường `local`.

- [ ] **Step 6: Chạy lại, xác nhận PASS**

Run: `bash tests/render-apps.sh && bash tests/compare-with-base.sh && echo OK`
Expected: `OK`, không có diff.

- [ ] **Step 7: Commit**

```bash
git add charts/spring-service apps/*/values.yaml apps/*/values-local.yaml tests/render-apps.sh tests/compare-with-base.sh
git commit -m "Split per-environment values and add a shared image registry to the chart"
```

---

### Task 3: `platform/nginx-ingress`

**Files:**
- Create: `platform/nginx-ingress/Chart.yaml`, `platform/nginx-ingress/values.yaml`, `platform/nginx-ingress/values-local.yaml`
- Create: `tests/render-platform.sh`

**Interfaces:**
- Produces: thư mục `platform/<add-on>/` = umbrella chart + `values.yaml` + `values-<môi trường>.yaml`; Application tên `nginx-ingress`, namespace `nginx-ingress` (Task 5 sinh ra).

- [ ] **Step 1: Viết `tests/render-platform.sh`**

Render chuẩn từ chart gốc với đúng values của `argocd/nginx-ingress-application.yaml` ở `6edea8d`:
`helm template nginx-ingress nginx-ingress --repo https://helm.nginx.com/stable --version 2.8.0 -n nginx-ingress --include-crds --set controller.ingressClass.name=nginx --set controller.ingressClass.setAsDefaultIngress=true --set controller.service.type=LoadBalancer`.
Render mới: `helm dependency build platform/nginx-ingress` rồi `helm template nginx-ingress platform/nginx-ingress -n nginx-ingress --include-crds -f values.yaml -f values-local.yaml`. Bỏ dòng `helm.sh/chart:`, `diff -u`; khác → thoát 1. Thêm kiểm tra: bản mới có `name: nginx-ingress-controller` và `ingressclass.kubernetes.io/is-default-class: "true"`.

- [ ] **Step 2: Chạy, xác nhận FAIL** (chưa có `platform/nginx-ingress`)

- [ ] **Step 3: Viết chart**

  - `Chart.yaml`: `name: platform-nginx-ingress` (khác tên dependency cho dễ đọc; tên tài nguyên lấy từ release = tên Application), `version: 0.1.0`, dependency `nginx-ingress` `2.8.0` từ `https://helm.nginx.com/stable`.
  - `values.yaml`: `nginx-ingress.controller.ingressClass.{name: nginx, setAsDefaultIngress: true}`.
  - `values-local.yaml`: `nginx-ingress.controller.service.type: LoadBalancer` (comment: trên k3d, servicelb của k3s nhận LoadBalancer; trên AWS sẽ là NLB).

- [ ] **Step 4: Chạy lại, xác nhận PASS**

Run: `bash tests/render-platform.sh && echo OK`
Expected: `OK`.

- [ ] **Step 5: Commit**

```bash
git add platform tests/render-platform.sh
git commit -m "Move the NGINX Ingress Controller into platform/ as an umbrella chart"
```

---

### Task 4: Root Terraform `infra/local-ca`

**Files:**
- Create: `infra/local-ca/versions.tf`, `infra/local-ca/main.tf`, `infra/local-ca/outputs.tf`, `infra/local-ca/tests/local_ca.tftest.hcl`

**Interfaces:**
- Produces: output `ca_cert_pem` (string), `ca_private_key_pem` (string, sensitive); file `infra/local-ca/.local/ca.crt`; state `infra/local-ca/terraform.tfstate` (backend local mặc định).

- [ ] **Step 1: Viết test**

```hcl
mock_provider "tls" {}
mock_provider "local" {}

run "ca_is_long_lived_signing_cert" {
  command = plan
  assert {
    condition     = tls_self_signed_cert.ca.is_ca_certificate == true
    error_message = "CA phải là cert CA"
  }
  assert {
    condition     = tls_self_signed_cert.ca.validity_period_hours == 87600
    error_message = "CA có hạn 10 năm"
  }
  assert {
    condition     = contains(tls_self_signed_cert.ca.allowed_uses, "cert_signing")
    error_message = "CA phải ký được cert"
  }
  assert {
    condition     = endswith(local_file.ca_cert.filename, ".local/ca.crt")
    error_message = "Cert CA xuất ra .local/ca.crt"
  }
}
```

- [ ] **Step 2: Chạy, xác nhận FAIL**

Run: `terraform -chdir=infra/local-ca init -input=false && terraform -chdir=infra/local-ca test`
Expected: FAIL (chưa có resource).

- [ ] **Step 3: Viết `versions.tf`, `main.tf`, `outputs.tf`**

`tls_private_key.ca` (RSA 2048), `tls_self_signed_cert.ca` (subject CN `deloyment-k3s local CA`, `allowed_uses = ["cert_signing", "crl_signing", "digital_signature"]`), `local_file.ca_cert` (`${path.module}/.local/ca.crt`, quyền `0644`).

- [ ] **Step 4: Chạy test, xác nhận PASS; `terraform fmt -check -recursive infra` sạch**

- [ ] **Step 5: Apply thật và kiểm tra**

Run: `terraform -chdir=infra/local-ca apply -auto-approve && openssl x509 -in infra/local-ca/.local/ca.crt -noout -subject -ext basicConstraints && git status --short infra`
Expected: subject có `deloyment-k3s local CA`, `CA:TRUE`; `git status` không liệt kê `terraform.tfstate` hay `.local/`.

- [ ] **Step 6: Commit**

```bash
git add infra/local-ca/*.tf infra/local-ca/tests infra/local-ca/.terraform.lock.hcl
git commit -m "Add a long-lived local CA as its own Terraform root"
```

---

### Task 5: Module Terraform `infra/modules/platform`

**Files:**
- Create: `infra/modules/platform/versions.tf`, `variables.tf`, `namespaces.tf`, `argocd.tf`, `tls.tf`, `cluster.tf`, `applicationsets.tf`, `applicationsets.yaml`, `outputs.tf`
- Create: `infra/modules/platform/tests/platform.tftest.hcl`

**Interfaces:**
- Consumes: quy ước `values-<environment>.yaml` (Task 2, 3); `global.imageRegistry` (Task 2).
- Produces: module nhận biến
  - `environment` (string), `repo_url` (string), `repo_revision` (string), `image_registry` (string), `argocd_host` (string)
  - `argocd_chart_version` (string, mặc định `"10.11.7"`), `argocd_apps_chart_version` (string, mặc định `"2.0.10"`)
  - `tls_ingresses` (`map(object({ host = string, namespace = string, secret_name = string }))`, mặc định `{}`)
  - `tls_ca` (`object({ cert_pem = string, private_key_pem = string })`, mặc định `null`, sensitive). Validation: `tls_ingresses` không rỗng thì `tls_ca` khác `null`.
- Produces: output `argocd_url` (`https://<argocd_host>`). Tên resource dùng trong test: `helm_release.argocd`, `helm_release.argocd_apps`, `kubernetes_namespace_v1.this` (for_each theo tên namespace), `tls_locally_signed_cert.leaf` và `kubernetes_secret_v1.tls` (for_each theo khoá của `tls_ingresses`), `kubernetes_secret_v1.cluster`.

- [ ] **Step 1: Viết test**

```hcl
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "tls" {}

variables {
  environment    = "local"
  repo_url       = "https://github.com/DucHiep2517/deloyment-k3s.git"
  repo_revision  = "terraform-local"
  image_registry = "k3d-registry.localhost:5001"
  argocd_host    = "argocd.localhost"
  tls_ca         = { cert_pem = "ca-cert", private_key_pem = "ca-key" }
  tls_ingresses = {
    argocd  = { host = "argocd.localhost", namespace = "argocd", secret_name = "argocd-ingress-tls" }
    gateway = { host = "gateway.localhost", namespace = "v3m", secret_name = "gateway-tls" }
  }
}

run "argocd_release" {
  command = plan
  assert {
    condition     = helm_release.argocd.name == "argocd" && helm_release.argocd.chart == "argo-cd" && helm_release.argocd.version == "10.11.7"
    error_message = "Release argocd, chart argo-cd 10.11.7"
  }
  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).server.ingress.extraTls[0].secretName == "argocd-ingress-tls"
    error_message = "Ingress UI dùng Secret argocd-ingress-tls"
  }
  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).server.ingress.annotations["nginx.org/ssl-services"] == "argocd-server"
    error_message = "NGINX gọi argocd-server bằng HTTPS"
  }
}

run "tls_secrets" {
  command = plan
  assert {
    condition     = length(kubernetes_secret_v1.tls) == 2 && kubernetes_secret_v1.tls["gateway"].metadata[0].namespace == "v3m" && kubernetes_secret_v1.tls["gateway"].type == "kubernetes.io/tls"
    error_message = "Mỗi host một Secret TLS đúng namespace"
  }
  assert {
    condition     = tls_locally_signed_cert.leaf["gateway"].validity_period_hours == 19800
    error_message = "Cert lá 825 ngày"
  }
  assert {
    condition     = contains(keys(kubernetes_namespace_v1.this), "v3m") && contains(keys(kubernetes_namespace_v1.this), "argocd")
    error_message = "Terraform tạo namespace chứa Secret"
  }
}

run "cluster_secret_bridge" {
  command = plan
  assert {
    condition     = kubernetes_secret_v1.cluster.metadata[0].name == "in-cluster" && kubernetes_secret_v1.cluster.metadata[0].labels["argocd.argoproj.io/secret-type"] == "cluster" && kubernetes_secret_v1.cluster.metadata[0].labels["environment"] == "local"
    error_message = "Secret cluster in-cluster có label environment"
  }
  assert {
    condition     = kubernetes_secret_v1.cluster.metadata[0].annotations["image_registry"] == "k3d-registry.localhost:5001" && kubernetes_secret_v1.cluster.metadata[0].annotations["repo_revision"] == "terraform-local"
    error_message = "Annotation mang thông tin hạ tầng"
  }
}

run "applicationsets" {
  command = plan
  assert {
    condition     = yamldecode(helm_release.argocd_apps.values[0]).applicationsets.apps.generators[0].matrix.generators[1].git.files[0].path == "apps/*/values-{{ .metadata.labels.environment }}.yaml"
    error_message = "apps chỉ deploy thư mục có values-<environment>.yaml"
  }
  assert {
    condition     = yamldecode(helm_release.argocd_apps.values[0]).applicationsets.platform.generators[0].matrix.generators[1].git.files[0].path == "platform/*/values-{{ .metadata.labels.environment }}.yaml"
    error_message = "platform chỉ deploy thư mục có values-<environment>.yaml"
  }
  assert {
    condition     = yamldecode(helm_release.argocd_apps.values[0]).applicationsets.apps.template.spec.source.helm.valuesObject.global.imageRegistry == "{{ .metadata.annotations.image_registry }}"
    error_message = "apps nhận global.imageRegistry từ annotation"
  }
  assert {
    condition     = contains(yamldecode(helm_release.argocd_apps.values[0]).applicationsets.platform.template.spec.syncPolicy.syncOptions, "ServerSideApply=true")
    error_message = "platform cần ServerSideApply cho CRD lớn"
  }
}

run "no_tls_without_ingresses" {
  command = plan
  variables {
    tls_ingresses = {}
    tls_ca        = null
  }
  assert {
    condition     = length(kubernetes_secret_v1.tls) == 0
    error_message = "Không có host thì không tạo Secret TLS"
  }
}

run "tls_requires_ca" {
  command = plan
  variables {
    tls_ca = null
  }
  expect_failures = [var.tls_ca]
}
```

- [ ] **Step 2: Chạy, xác nhận FAIL**

Run: `terraform -chdir=infra/modules/platform init -input=false -backend=false && terraform -chdir=infra/modules/platform test`
Expected: FAIL.

- [ ] **Step 3: Viết `versions.tf`, `variables.tf`, `namespaces.tf`, `argocd.tf`, `tls.tf`, `cluster.tf`**

  - `namespaces.tf`: `kubernetes_namespace_v1.this` for_each = `toset(concat(["argocd"], [for t in values(var.tls_ingresses) : t.namespace]))`.
  - `argocd.tf`: `helm_release.argocd` — repository `https://argoproj.github.io/argo-helm`, namespace từ `kubernetes_namespace_v1.this["argocd"]`, `create_namespace = false`, values = `yamlencode` của: `global.domain = var.argocd_host`; `server.ingress` = `enabled: true`, `ingressClassName: nginx`, 3 annotation như Global Constraints/spec 7.3 (`nginx.org/ssl-services: argocd-server`, `nginx.org/proxy-buffering: "false"`, `nginx.org/ssl-redirect: "false"`), `tls: false`, `extraTls: [{hosts: [argocd_host], secretName: argocd-ingress-tls}]`. (Đã kiểm tra: chart 10.11.7 với values này render Ingress `argocd-server` → Service `argocd-server` cổng 443, `tls` dùng `argocd-ingress-tls`.)
  - `tls.tf`: mỗi phần tử `tls_ingresses` → `tls_private_key.leaf` (RSA 2048), `tls_cert_request.leaf` (CN = host, `dns_names = [host]`), `tls_locally_signed_cert.leaf` (`validity_period_hours = 19800`, `early_renewal_hours = 720`, `allowed_uses = ["key_encipherment", "digital_signature", "server_auth"]`, ký bằng `var.tls_ca`), `kubernetes_secret_v1.tls` (type `kubernetes.io/tls`, `tls.crt`/`tls.key`).
  - `cluster.tf`: `kubernetes_secret_v1.cluster` theo Global Constraints; `data` gồm `name = "in-cluster"`, `server = "https://kubernetes.default.svc"`, `config = jsonencode({ tlsClientConfig = { insecure = false } })`.

- [ ] **Step 4: Viết `applicationsets.yaml` và `applicationsets.tf`**

`helm_release.argocd_apps`: chart `argocd-apps`, version từ biến, namespace `argocd`, `values = [file("${path.module}/applicationsets.yaml")]`, `depends_on = [helm_release.argocd]` (cần CRD). File tĩnh, mọi giá trị theo môi trường đến từ Secret cluster:

```yaml
# ApplicationSet chung cho mọi môi trường. Giá trị theo môi trường lấy từ Secret cluster
# (label environment, annotation repo_url / repo_revision / image_registry) do Terraform ghi.
# Một thư mục chỉ được deploy lên môi trường X khi có file values-X.yaml.
applicationsets:
  platform:
    namespace: argocd
    goTemplate: true
    goTemplateOptions: ["missingkey=error"]
    generators:
      - matrix:
          generators:
            - clusters:
                selector:
                  matchExpressions:
                    - { key: environment, operator: Exists }
            - git:
                repoURL: '{{ .metadata.annotations.repo_url }}'
                revision: '{{ .metadata.annotations.repo_revision }}'
                files:
                  - path: 'platform/*/values-{{ .metadata.labels.environment }}.yaml'
    syncPolicy:
      preserveResourcesOnDeletion: true
    template:
      metadata:
        name: '{{ .path.basename }}'
      spec:
        project: default
        source:
          repoURL: '{{ .metadata.annotations.repo_url }}'
          targetRevision: '{{ .metadata.annotations.repo_revision }}'
          path: '{{ .path.path }}'
          helm:
            valueFiles: [values.yaml, 'values-{{ .metadata.labels.environment }}.yaml']
        destination:
          server: '{{ .server }}'
          namespace: '{{ .path.basename }}'
        syncPolicy:
          automated: { prune: true, selfHeal: true }
          syncOptions: [CreateNamespace=true, ServerSideApply=true]
  apps:
    # như platform, khác: files path 'apps/*/values-{{ .metadata.labels.environment }}.yaml',
    # helm.valuesObject.global.imageRegistry: '{{ .metadata.annotations.image_registry }}',
    # syncOptions: [CreateNamespace=true]
```

- [ ] **Step 5: Chạy test, xác nhận PASS; `terraform fmt -check -recursive infra` và `terraform -chdir=infra/modules/platform validate` sạch**

- [ ] **Step 6: Commit**

```bash
git add infra/modules/platform
git commit -m "Add the platform module that bootstraps Argo CD and the GitOps bridge"
```

---

### Task 6: Root `infra/envs/local`, `make up` và chạy thật từ đầu

**Files:**
- Create: `infra/envs/local/versions.tf`, `providers.tf`, `main.tf`, `variables.tf`, `outputs.tf`
- Modify: `Makefile` (thêm `ca`, `platform`, `up`, `test`)
- Delete: `argocd/apps-appset.yaml`, `argocd/argocd-server-ingress.yaml`, `argocd/nginx-ingress-application.yaml`

**Interfaces:**
- Consumes: module `platform` (Task 5), output `ca_cert_pem`/`ca_private_key_pem` của `infra/local-ca` (Task 4), target Make của Task 1.
- Produces: `make up`, `make test`; biến `repo_revision` (mặc định `"terraform-local"`).

- [ ] **Step 1: Viết root `infra/envs/local`**

  - Provider `kubernetes` và `helm` (cú pháp helm 3.x: `kubernetes = { config_path = "~/.kube/config", config_context = "k3d-local" }`).
  - `data "terraform_remote_state" "ca"` backend `local`, path `${path.module}/../../local-ca/terraform.tfstate`.
  - `module "platform"` với giá trị trong Global Constraints, `tls_ca` từ remote state.
  - Output `argocd_url`, `ca_cert_file` (đường dẫn tuyệt đối tới `infra/local-ca/.local/ca.crt`).

- [ ] **Step 2: Thêm target Make**

  - `ca`: `terraform -chdir=infra/local-ca init -input=false && ... apply -auto-approve`.
  - `platform`: in cảnh báo nếu `git rev-parse HEAD` khác `git ls-remote origin refs/heads/<repo_revision>` (Argo CD sẽ không thấy commit chưa push); rồi `init` + `apply -auto-approve` trong `infra/envs/local`; cuối cùng in `argocd_url`, `ca_cert_file` và lệnh lấy mật khẩu admin.
  - `up`: `preflight registry ca cluster platform` theo thứ tự.
  - `test`: `terraform fmt -check -recursive infra`, `terraform test` ở `infra/local-ca` và `infra/modules/platform`, `bash tests/render-apps.sh`, `bash tests/render-platform.sh`.

- [ ] **Step 3: Xoá `argocd/` và chạy `make test`**

Run: `git rm -q argocd/*.yaml && make test`
Expected: mọi test PASS.

- [ ] **Step 4: Commit**

```bash
git add infra/envs/local/*.tf infra/envs/local/.terraform.lock.hcl Makefile
git commit -m "Bring up the whole local platform with make up"
```

- [ ] **Step 5: Review Focus #5 — cảnh báo commit chưa push**

Run (nhánh chưa push): `make up 2>&1 | tee /dev/stderr | grep -c "origin"`
Expected: có dòng cảnh báo nêu commit hiện tại chưa có trên `origin/terraform-local`; số đếm ≥ 1. Terraform vẫn apply xong.

- [ ] **Step 6: Hỏi người dùng xác nhận push nhánh `terraform-local` lên `origin`; được đồng ý thì `git push -u origin terraform-local`**

- [ ] **Step 7: Đưa image vào registry**

Run: `for i in gateway-server:1.0.1 app-customer-service:1.0.0 sync-data-crm:1.0.0; do make push-image IMAGE=$i; done && curl -s localhost:5001/v2/_catalog`
Expected: catalog có 3 image.

- [ ] **Step 8: Dựng từ đầu**

Run: `make down && make up`
Expected: kết thúc không lỗi, không còn cảnh báo chưa push, in `argocd_url`.

- [ ] **Step 9: Kiểm tra theo spec mục 8**

Run (chờ tới 5 phút cho Argo CD sync):
```bash
kubectl --context k3d-local get applications -n argocd
CA=infra/local-ca/.local/ca.crt
curl -s --cacert $CA https://argocd.localhost/api/version
curl -s -o /dev/null -w '%{http_code}\n' --cacert $CA https://gateway.localhost/actuator/health
curl -s -o /dev/null -w '%{http_code}\n' http://gateway.localhost:8080/actuator/health
terraform -chdir=infra/envs/local plan -detailed-exitcode -input=false >/dev/null; echo "plan_exit=$?"
```
Expected: `nginx-ingress`, `v3m` Synced/Healthy; `hr-backend`, `questlab` Synced (Degraded vì image chưa build là đúng); version `v3.5.7`; hai `curl` gateway trả mã do app trả về (không phải `000`, không phải 404/502 của NGINX); `plan_exit=0`.

- [ ] **Step 10: Review Focus #3 — dựng lại giữ CA và image**

Run: `F1=$(openssl x509 -in infra/local-ca/.local/ca.crt -noout -fingerprint -sha256); make down && make up; F2=$(openssl x509 -in infra/local-ca/.local/ca.crt -noout -fingerprint -sha256); [ "$F1" = "$F2" ] && echo SAME_CA; curl -s localhost:5001/v2/_catalog`
Expected: `SAME_CA`; catalog vẫn 3 image; lặp lại Step 9 cho kết quả như cũ.

- [ ] **Step 11: Spec mục 8.8 — `dev-cluster` không bị ảnh hưởng**

Run: `make down && k3d cluster start dev-cluster && kubectl --context k3d-dev-cluster wait --for=condition=Ready nodes --all --timeout=180s && kubectl --context k3d-dev-cluster get applications -n argocd`
Expected: 4 Application như trước (`hr-backend`, `nginx-ingress`, `questlab`, `v3m`), các app trong `apps/` vẫn ở `dev-cluster-last`. Agent crash-loop với `failed to find interface with specified node ip` → `docker stop` hai agent rồi `docker start` lần lượt `k3d-dev-cluster-agent-0`, `k3d-dev-cluster-agent-1`.
Sau đó trả về trạng thái làm việc: `k3d cluster stop dev-cluster && make up`.

---

### Task 7: Tài liệu

**Files:**
- Modify: `docs/k3d-argocd-setup.md`, `docs/build-docker-image.md` (mục 4, mục 5, "Gộp cả quy trình", bảng lỗi), `README.md`

**Interfaces:**
- Consumes: target Make (Task 1, 6), cấu trúc thư mục (spec 7.1), quyết định bỏ `dev-cluster` (spec 7.7).

- [ ] **Step 1: Viết lại `docs/k3d-argocd-setup.md`**

  - Tổng quan + cấu trúc repo + đường đi request theo cluster `local`.
  - Mục 2–6 cũ thay bằng: chuẩn bị (thêm `terraform`), `make up`, Terraform làm gì (2 root, module, Secret cluster), ApplicationSet và quy tắc `values-<môi trường>.yaml`.
  - Mục HTTPS: CA local, tin CA một lần bằng `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain infra/local-ca/.local/ca.crt`, thêm host TLS = thêm phần tử `tls_ingresses` trong `infra/envs/local/main.tf`.
  - Giữ và cập nhật: "Bật lại cluster đã có" (`make up` hoặc `k3d cluster start local`), "Thêm service", "Thêm hệ thống" (thêm bước tạo `values-local.yaml`), "Ra phiên bản mới" (`make push-image`), "Lỗi thường gặp" (thêm: agent crash-loop sau khi start → start lần lượt từng agent; ApplicationSet không sinh Application → nhánh/commit chưa push hoặc thiếu `values-local.yaml`; `make up` báo cổng bị chiếm).
  - Mục mới "`dev-cluster` (đóng băng)": theo spec 7.7 — bật/tắt luân phiên với `local`, vì sao không nhận thay đổi mới, lệnh trỏ lại tag (Task 0 Step 3), image vẫn dùng `k3d image import`.

- [ ] **Step 2: Cập nhật `docs/build-docker-image.md`** — `k3d image import ... -c dev-cluster` → `make push-image IMAGE=<tên>:<tag>`; tag trong `values.yaml` giữ tên ngắn (registry do Argo CD thêm vào).

- [ ] **Step 3: Cập nhật `README.md`** — một đoạn: repo này là gì, `make up`, link 2 doc.

- [ ] **Step 4: Kiểm tra**

Run: `grep -rn "dev-cluster\|k3d image import\|argocd/" docs/*.md README.md`
Expected: chỉ còn trong mục "`dev-cluster` (đóng băng)" và ghi chú lịch sử.

- [ ] **Step 5: Commit**

```bash
git add docs/k3d-argocd-setup.md docs/build-docker-image.md README.md
git commit -m "Document the make up workflow for the local platform"
```

---

### Task 8: Merge vào `main` và push

**Files:**
- Modify: `infra/envs/local/variables.tf` (`repo_revision` mặc định `"main"`)

- [ ] **Step 1: Đổi `repo_revision` về `main`, chạy `make test`, commit trên nhánh**

```bash
git commit -am "Point the local environment at main"
```

- [ ] **Step 2: Merge và push**

Run: `git switch main && git merge --ff-only terraform-local && git push origin main`
Expected: push thành công. `dev-cluster` không bị ảnh hưởng vì đã trỏ vào tag.

- [ ] **Step 3: Áp dụng lên cluster `local`**

Run: `make up && kubectl --context k3d-local -n argocd get applications -o custom-columns=NAME:.metadata.name,REV:.spec.source.targetRevision,SYNC:.status.sync.status`
Expected: mọi Application có `REV` = `main`, Synced.

