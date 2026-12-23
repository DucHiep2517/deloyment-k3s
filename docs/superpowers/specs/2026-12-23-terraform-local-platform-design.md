# Thiết kế: dựng nền tảng local bằng Terraform + Argo CD (giai đoạn 1)

- **Ngày:** 23/12/2026
- **Nhánh:** `terraform-local`
- **Đối tượng đọc:** người triển khai repo `deloyment-k3s`, sau này là người dựng môi trường AWS
- **Phạm vi:** giai đoạn 1 (k3d trên máy local). Giai đoạn 2 (AWS) chỉ mô tả khung để giai đoạn 1 không phải làm lại.

## 1. Mục đích

Có rất nhiều hệ thống, mỗi hệ thống nhiều service. Cần **một nơi** khai báo toàn bộ, từ hạ tầng mạng (AWS, sắp triển khai) tới triển khai trên Kubernetes (hiện là k3d, sau này EKS).

"Một nơi" = **một repo + một lệnh dựng** (`make up`), không bắt buộc một công cụ.

Hiện trạng: các bước dựng nền đều gõ tay theo `docs/k3d-argocd-setup.md`: `k3d cluster create`, `kubectl apply` Argo CD, `openssl` tạo cert, `kubectl create secret tls`, `kubectl apply` 3 file trong `argocd/`, `k3d image import` từng image. Dựng lại cluster mất nhiều bước và dễ sót (ví dụ quên tạo Secret `gateway-tls`).

## 2. Mục tiêu

- Từ máy trống (đã cài công cụ), `make up` dựng xong cluster local, Argo CD, add-on và mọi hệ thống trong `apps/`.
- Phần dựng nền viết sao cho giai đoạn AWS dùng lại được: chỉ thay lớp tạo cluster.
- Thông tin hạ tầng (ở giai đoạn 1 là registry image) đi từ Terraform sang ứng dụng qua Argo CD, không chép tay vào `values.yaml`.
- Cách thêm service, thêm hệ thống giữ nguyên như hiện nay: sửa `apps/`, push.

## 3. Không làm (giai đoạn 1)

- Mọi thứ trên AWS.
- Thêm add-on mới (metrics-server, Prometheus/Grafana, cert-manager…). Giai đoạn 1 chỉ chuyển `nginx-ingress` sẵn có vào khung mới; add-on khác thêm sau bằng cách tạo thư mục trong `platform/`.
- Quản lý secret ứng dụng (mật khẩu DB…).
- CI/CD build image.
- Argo CD tự quản lý chính nó.
- Sửa `dev-cluster`, ngoài việc đóng băng nó (xem 7.7).

## 4. Không được xảy ra (anti-goal)

- Terraform quản lý workload ứng dụng (Deployment/Service của `apps/`): hai bên giành nhau.
- Private key, file state Terraform lọt lên Git.
- Làm hỏng `dev-cluster` (đang dùng làm dự phòng).

## 5. Ràng buộc

- Máy Apple Silicon (arm64), 16 GiB RAM. Image build ra `linux/arm64`.
- Không chạy được 2 cluster cùng lúc (RAM, và trùng cổng 8080/443/8443). Thử nghiệm phải `k3d cluster stop dev-cluster` trước.
- Argo CD đọc manifest từ GitHub (repo public `DucHiep2517/deloyment-k3s`), không đọc máy local. Muốn thử nhánh `terraform-local` thì nhánh phải được push.
- Máy chưa cài `terraform`.
- Giữ Argo CD `v3.5.7` như cluster hiện tại.

## 6. Các cách đã cân nhắc

| Cách | Mô tả | Đánh đổi | Kết quả |
|---|---|---|---|
| **A** | Terraform: cluster (AWS) + dựng nền (Argo CD, secret, thông tin cluster). Argo CD: add-on + ứng dụng. Nối bằng mẫu GitOps Bridge | Hai công cụ; thông tin hạ tầng sang app đi gián tiếp qua Argo CD | **Chọn** |
| B | Như A nhưng add-on cài bằng `helm_release` trong Terraform | Nâng add-on phải `terraform apply`; `helm_release` hay kẹt khi nâng CRD | Không chọn |
| C | Toàn bộ bằng Terraform, bỏ Helm chart và Argo CD | Mất GitOps (push = deploy, self-heal, rollback); state phình theo số service; secret ứng dụng nằm trong state | Không chọn |

Lý do chọn A: nhiều service, deploy thường xuyên → giữ GitOps cho ứng dụng; Terraform lo phần ít thay đổi và phần phụ thuộc hạ tầng.

## 7. Kiến trúc

```
                    make up ENV=local
                           │
     ┌─────────────────────┴──────────────────────┐
     ▼                                            ▼
 Lớp 1: cluster                            Lớp 2: dựng nền (Terraform, infra/envs/local)
 k3d registry + k3d/cluster.yaml           ├─ helm_release argo-cd (v3.5.7, kèm Ingress UI)
 (AWS: Terraform network + eks)            ├─ CA local + cert cho từng host + Secret TLS
                                           ├─ Secret "cluster" của Argo CD (GitOps Bridge):
                                           │     label environment=local
                                           │     annotation repo_url, repo_revision, image_registry
                                           └─ ApplicationSet platform + apps
                                                       │
                                                       ▼
                                    Argo CD (đọc GitHub, nhánh = repo_revision)
                                    ├─ platform/<add-on>/  -> Application <add-on>   (nginx-ingress)
                                    └─ apps/<hệ thống>/    -> Application <hệ thống> (v3m, hr-backend, questlab)
```

### 7.1 Cấu trúc repo sau giai đoạn 1

```
deloyment-k3s/
├── Makefile                          # make up / down / push-image
├── k3d/
│   └── cluster.yaml                  # cấu hình cluster k3d "local" (khai báo, thay lệnh k3d cluster create)
├── infra/
│   ├── modules/
│   │   └── platform/                 # Argo CD, TLS, cluster secret, ApplicationSet. Dùng lại cho AWS
│   ├── local-ca/                     # CA local, state riêng, sống qua make down
│   └── envs/
│       └── local/                    # provider trỏ context k3d-local, gọi module platform
├── platform/
│   └── nginx-ingress/                # umbrella chart: dependency nginx-ingress 2.8.0 + values
├── apps/                             # như cũ, thêm values-local.yaml mỗi hệ thống
├── charts/spring-service/            # thêm hỗ trợ registry dùng chung
└── docs/
```

Thư mục `argocd/` bị xoá trên nhánh này: 3 file trong đó được thay bằng Terraform (Ingress của Argo CD, ApplicationSet) và `platform/nginx-ingress/`. `main` vẫn giữ nguyên cho `dev-cluster` tới khi merge.

### 7.2 Lớp 1: cluster local

- File `k3d/cluster.yaml` (định dạng config của k3d) thay lệnh `k3d cluster create` trong doc: 1 server + 2 agent, map cổng `8080:80`, `443:443`, `8443:443` vào loadbalancer, tắt Traefik.
- Tên cluster: **`local`** → kubectl context `k3d-local`. Tên khác `dev-cluster` để không đụng cluster cũ.
- **Registry image local** do k3d tạo (container riêng), cluster dùng registry này. Registry phải **tồn tại độc lập với cluster**: xoá/dựng lại cluster không mất image, không phải import lại từng image. Từ máy push vào qua cổng trên localhost; trong cluster kéo về qua tên container của registry.
  - Lý do: giai đoạn thử nghiệm sẽ dựng lại cluster nhiều lần; với `k3d image import` thì mỗi lần dựng lại phải nạp lại mọi image. Registry local cũng tương ứng với ECR ở giai đoạn AWS.

### 7.3 Lớp 2: module Terraform `platform`

Dùng lại nguyên vẹn ở giai đoạn AWS. Đầu vào (biến) tối thiểu:

| Biến | Ý nghĩa | Giá trị local |
|---|---|---|
| `environment` | Tên môi trường, chọn file `values-<environment>.yaml` | `local` |
| `repo_url` | Repo Git Argo CD đọc | `https://github.com/DucHiep2517/deloyment-k3s.git` |
| `repo_revision` | Nhánh Argo CD đọc | `terraform-local` (đổi thành `main` khi merge) |
| `image_registry` | Registry chứa image ứng dụng | địa chỉ registry k3d nhìn từ trong cluster |
| `argocd_host` | Host UI Argo CD | `argocd.localhost` |
| `tls_ingresses` | Danh sách host cần cert: host, namespace, tên Secret. Để trống = không tạo cert (AWS dùng cách khác) | `argocd.localhost` → `argocd/argocd-ingress-tls`; `gateway.localhost` → `v3m/gateway-tls` |
| `tls_ca` | Cert + private key (PEM) của CA dùng để ký cert lá. Chỉ cần khi `tls_ingresses` có giá trị | đọc từ output của `infra/local-ca` |

Thành phần:

1. **Argo CD**: `helm_release` chart `argo-cd` (repo argo-helm), ghim phiên bản chart có app version `v3.5.7`. Release name `argocd` để tên Service là `argocd-server`.
   - Ingress UI cấu hình trong values của chart, giữ hành vi hiện tại của `argocd/argocd-server-ingress.yaml`: class `nginx`, annotation `nginx.org/ssl-services: argocd-server`, `nginx.org/proxy-buffering: "false"`, `nginx.org/ssl-redirect: "false"`; TLS dùng Secret **`argocd-ingress-tls`** (không dùng `argocd-server-tls`, tên Argo CD dành riêng).
   - `argocd-server` giữ TLS (không bật `server.insecure`), như hiện tại.
2. **TLS local**: module ký cert cho từng host trong `tls_ingresses` bằng CA nhận từ biến `tls_ca`, rồi tạo Secret kiểu `kubernetes.io/tls` trong namespace tương ứng.
   - **CA nằm ngoài module, ở Terraform root riêng `infra/local-ca/` với state riêng**, để CA sống qua `make down` giống registry: dựng lại cluster bao nhiêu lần thì macOS vẫn chỉ cần tin CA **một lần**. `infra/local-ca/` xuất file cert của CA ra thư mục đã gitignore để `curl --cacert` hoặc thêm vào Keychain.
   - Cert lá có hạn tối đa 825 ngày (giới hạn của macOS với cert được tin).
   - Thay hẳn thư mục `certs/` và các lệnh `openssl`/`kubectl create secret` trong doc.
   - Namespace chứa Secret (ví dụ `v3m`) do Terraform tạo nếu chưa có; Application của Argo CD vẫn để `CreateNamespace=true`, không xung đột.
3. **Thông tin cluster (GitOps Bridge)**: Secret `in-cluster` trong namespace `argocd`, label `argocd.argoproj.io/secret-type: cluster`, trỏ `https://kubernetes.default.svc`.
   - Label `environment: <environment>`.
   - Annotation `repo_url`, `repo_revision`, `image_registry`.
   - Giai đoạn AWS thêm annotation mới vào đây (ARN IAM role của add-on, domain…), không phải sửa ApplicationSet.
4. **ApplicationSet**: tạo bằng `helm_release` chart `argocd-apps` (argo-helm), không dùng `kubernetes_manifest` vì `kubernetes_manifest` cần CRD của Argo CD có sẵn lúc `plan`, cluster mới thì chưa có.
   - `platform`: generator matrix = cluster (lọc theo label `environment`) × thư mục Git `platform/*` (repo/nhánh lấy từ annotation của cluster). Mỗi thư mục → Application cùng tên, namespace cùng tên. Sync option `CreateNamespace=true`, `ServerSideApply=true` (CRD của nginx-ingress lớn).
   - `apps`: như trên với `apps/*`. Truyền `global.imageRegistry` = annotation `image_registry` vào Helm. Sync option `CreateNamespace=true`.
   - **Mỗi môi trường tự chọn thư mục nào được deploy**: một thư mục trong `platform/` hoặc `apps/` chỉ được deploy lên môi trường `X` khi nó có file `values-X.yaml` (generator Git kiểu *files* khớp `*/values-<environment>.yaml`, thay vì kiểu *directories*). Nhờ vậy add-on chỉ dành cho AWS (aws-load-balancer-controller, external-dns…) không bị cài lên k3d, và hệ thống chưa sẵn sàng cho AWS không bị đẩy lên AWS. Giai đoạn 2 không phải sửa ApplicationSet.
     - Hệ quả với cách làm hằng ngày: thêm hệ thống = tạo thư mục + `values-<môi trường>.yaml` cho mỗi môi trường muốn chạy (file có thể gần như trống).
   - Cả hai: value file `values.yaml` + `values-<environment>.yaml`, `automated` + `prune` + `selfHeal`, `preserveResourcesOnDeletion: true` như ApplicationSet hiện tại.

### 7.4 `platform/nginx-ingress/`

Umbrella chart giống mô hình `apps/`: `Chart.yaml` khai báo dependency `nginx-ingress` 2.8.0 từ `https://helm.nginx.com/stable`, `values.yaml` chứa cấu hình đang có trong `argocd/nginx-ingress-application.yaml` (IngressClass `nginx`, mặc định, Service `LoadBalancer`), và `values-local.yaml` để bật nó cho môi trường local. Tên tài nguyên giữ như cũ (`nginx-ingress-controller`, namespace `nginx-ingress`).

Thêm add-on sau này = thêm một thư mục cùng kiểu.

### 7.5 `apps/` và `charts/spring-service`

- **Chart `spring-service`**: thêm hỗ trợ `global.imageRegistry`. Có giá trị thì image = `<registry>/<repository>:<tag>`, không có thì như cũ (`<repository>:<tag>`), để `main`/`dev-cluster` không bị ảnh hưởng. Tăng version chart.
- **Tách values theo môi trường**: `values.yaml` chỉ giữ cấu hình không đổi theo môi trường (cổng, resources, replica, route nội bộ của gateway…). Những gì phụ thuộc môi trường chuyển sang `values-local.yaml` của từng hệ thống: host Ingress (`*.localhost`), Secret TLS, annotation của NGINX, biến môi trường kiểu `ASPNETCORE_ENVIRONMENT=Development`.
- Tên service, alias, cách thêm service/hệ thống giữ nguyên.

### 7.6 Makefile

| Lệnh | Việc |
|---|---|
| `make up` (`ENV=local` mặc định) | Báo lỗi rõ nếu `dev-cluster` đang chạy hoặc cổng 8080/443/8443 bị chiếm → tạo registry nếu chưa có → `terraform apply` trong `infra/local-ca` (lần đầu tạo CA, các lần sau không đổi gì) → tạo cluster từ `k3d/cluster.yaml` nếu chưa có → `terraform init` + `apply` trong `infra/envs/local` |
| `make down` | Xoá cluster `local` và state của `infra/envs/local` (state đó chỉ mô tả cluster vừa xoá). **Giữ** registry, image và CA (`infra/local-ca`) |
| `make push-image IMAGE=<tên>:<tag>` | Gắn tag theo registry local rồi push |

Chạy lại `make up` trên cluster đã dựng phải an toàn (Terraform báo không có thay đổi).

### 7.7 Số phận của `dev-cluster`

**Quyết định (người dùng chọn, 23/12/2026):** **đóng băng `dev-cluster` làm dự phòng**, không xoá.

- Gắn tag Git `dev-cluster-last` vào commit `6edea8d` (trạng thái cuối của cách dựng cũ) và push tag.
- Trỏ ApplicationSet `apps` của `dev-cluster` vào tag đó thay vì `main` (`kubectl apply` bản `argocd/apps-appset.yaml` của tag, đổi `revision`/`targetRevision` thành `dev-cluster-last`).
- Kết quả: `dev-cluster` chạy được mãi như ở `6edea8d`, không nhận thay đổi của `main`, nên việc tách values và xoá `argocd/` trên `main` không làm hỏng nó. Đổi lại nó không được cập nhật nữa.
- Chỉ chạy một trong hai cluster mỗi lúc (RAM, trùng cổng): `k3d cluster stop local` trước khi `k3d cluster start dev-cluster`, và ngược lại.
- Image của `dev-cluster` vẫn nạp bằng `k3d image import`; cluster `local` dùng registry.
- Sau khi merge vào `main`: đổi `repo_revision` của môi trường `local` về `main`.

### 7.8 Bảo mật

- `.gitignore` thêm: `.terraform/`, `*.tfstate`, `*.tfstate.*`, thư mục xuất cert CA. Commit `.terraform.lock.hcl`.
- State Terraform chứa private key của CA và cert: chỉ để local ở giai đoạn 1; giai đoạn AWS chuyển sang S3 có mã hoá.
- Không có secret nào trong Git.

## 8. Kiểm tra (định nghĩa "xong")

1. `terraform fmt -check`, `terraform validate` sạch.
2. `helm template` render được `platform/nginx-ingress` và mọi hệ thống trong `apps/` với `values-local.yaml` + `global.imageRegistry`. So với bản render của `main` hiện tại: `values.yaml` + `values-local.yaml` cho ra cùng Deployment/Service/Ingress, chỉ khác image có thêm tiền tố registry.
3. Trên máy: `k3d cluster stop dev-cluster` → `make up` từ đầu thành công.
4. `kubectl get applications -n argocd`: `nginx-ingress`, `v3m` Synced/Healthy. `hr-backend`, `questlab` Synced; Healthy nếu image đã có trong registry (hiện image hai hệ thống này ghi "CHƯA BUILD").
5. `curl --cacert <CA> https://argocd.localhost/api/version` trả `v3.5.7`; `curl --cacert <CA> https://gateway.localhost/actuator/health` trả response của app; `http://gateway.localhost:8080` vẫn chạy.
6. `make up` lần hai: Terraform không có thay đổi.
7. `make down && make up`: dựng lại được, image không phải push lại.
8. Sau khi xong: `make down`, `k3d cluster start dev-cluster` → `dev-cluster` chạy bình thường.

## 9. Tài liệu

- Viết lại `docs/k3d-argocd-setup.md` theo luồng mới: mục 2–6 thay bằng `make up` + giải thích Terraform làm gì; mục HTTPS thay bằng CA local; giữ mục "Bật lại cluster đã có", "Thêm service", "Thêm hệ thống", "Lỗi thường gặp" (cập nhật lệnh).
- `docs/build-docker-image.md` mục 4: `k3d image import` → `make push-image`.
- README: thêm cấu trúc mới.
- Mục "`dev-cluster` (đóng băng)": cách bật/tắt, vì sao không nhận thay đổi mới, lệnh trỏ lại tag (7.7).

## 10. Giai đoạn 2 (AWS) — khung, chưa làm

```
infra/
├── modules/
│   ├── network/      # VPC, subnet, IGW, NAT, route table
│   ├── eks/          # EKS, node group, IAM cluster/node, EBS CSI, Pod Identity cho add-on
│   ├── ecr/          # repo image -> image_registry
│   ├── dns/          # Route53 (+ ACM nếu dùng ALB)
│   └── rds/          # DB + secret
└── envs/
    └── aws-dev/      # backend S3; gọi network + eks + ecr + dns + rds + platform (module của giai đoạn 1)
```

- Annotation của cluster secret thêm: domain, region, ARN IAM role của từng add-on; `image_registry` = URL ECR.
- `platform/` thêm: aws-load-balancer-controller, metrics-server, external-dns, cert-manager, kube-prometheus-stack, mỗi cái có `values-aws-dev.yaml` đọc giá trị từ annotation.
- `apps/*/values-aws-dev.yaml`: host thật, TLS theo cách được chọn.
- Quyết định để sau: ALB hay NGINX sau NLB; node Graviton (arm64) hay amd64; region; số AZ/NAT; RDS một hay nhiều AZ.

## 11. Để người triển khai tự quyết

- Phiên bản Terraform và provider (`helm`, `kubernetes`, `tls`, `local`): lấy bản ổn định mới nhất lúc làm, ghim theo major.
- Phiên bản chart `argo-cd` khớp `v3.5.7`, chart `argocd-apps`.
- Cổng host của registry local, tên registry.
- ApplicationSet viết trực tiếp trong values của `argocd-apps` hay file template riêng.
- Cách lặp tạo namespace/Secret trong Terraform.
- Chi tiết cú pháp `global.imageRegistry` trong helper của chart (xử lý trường hợp `global` không tồn tại).
- Generator *files* của Argo CD đọc nội dung file khớp thành tham số. Nếu điều đó gây vướng với `values-<env>.yaml` (khoá trùng tên tham số, file trống…), được phép đổi sang file đánh dấu riêng trong mỗi thư mục, miễn giữ quy tắc "thư mục tự chọn môi trường".

## 12. Bước tiếp theo

| Bước | Người phụ trách | Ghi chú |
|---|---|---|
| Duyệt thiết kế này | Chủ repo | |
| Viết kế hoạch triển khai chi tiết | Claude | Sau khi duyệt |
| Cài `terraform` | Chủ repo | Đã cài, v1.17.3 |
| Push nhánh `terraform-local` lên GitHub | Chủ repo xác nhận | Argo CD chỉ đọc được nhánh đã push |
