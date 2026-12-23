# Hướng dẫn dựng nền tảng local (k3d + Terraform + Argo CD)

Tài liệu này có 2 luồng:

- **Dựng mới hoặc bật lại** (máy mới, sau khi tắt máy / tắt Docker, sau khi xoá cluster) → [mục 2](#2-dựng-nền-tảng-make-up): chạy `make up`.
- **Làm việc hằng ngày** với các hệ thống (thêm service, ra phiên bản mới, HTTPS…) → [mục 5](#5-các-hệ-thống-trong-apps).

## Tổng quan

| Thành phần | Giá trị |
|---|---|
| Cluster | k3d `local` (1 server + 2 agent), k3s `v1.35.5+k3s1`, kubectl context `k3d-local`. Cấu hình: `k3d/cluster.yaml` |
| Registry image | k3d `k3d-registry.localhost`: từ máy push vào `localhost:5001` (chỉ mở trên `127.0.0.1`), trong cluster kéo về `k3d-registry.localhost:5001`. Sống qua `make down` |
| Terraform | `infra/local-ca` (CA local, state riêng) và `infra/envs/local` (gọi module `infra/modules/platform`) |
| Argo CD | `v3.5.7` (chart `argo-cd` 10.11.7), namespace `argocd`, do Terraform cài |
| Ingress controller | NGINX Ingress Controller (bản F5/NGINX), IngressClass `nginx`, do Argo CD cài từ `platform/nginx-ingress` |
| Argo CD Applications | ApplicationSet `platform` (mỗi thư mục `platform/*`) và `apps` (mỗi thư mục `apps/*`), chỉ thư mục có `values-local.yaml` |
| Argo CD UI | <https://argocd.localhost> (cổng 8443 cũng được) và <http://argocd.localhost:8080> |
| Cửa vào các hệ thống | `v3m`: <https://gateway.localhost> và <http://gateway.localhost:8080>, `hr-backend`: <http://hr.localhost:8080>, `questlab`: <http://questlab.localhost:8080> |
| Cluster cũ `dev-cluster` | Đóng băng làm dự phòng, xem [mục 9](#9-dev-cluster-đóng-băng) |

Cấu trúc repo:

```
deloyment-k3s/
├── Makefile                    # make up / down / push-image / test
├── k3d/cluster.yaml            # cấu hình cluster k3d "local"
├── infra/                      # Terraform
│   ├── local-ca/               #   CA local, state riêng (sống qua make down)
│   ├── modules/platform/       #   Argo CD, Secret TLS, Secret cluster, ApplicationSet (dùng lại cho AWS)
│   └── envs/local/             #   môi trường local: trỏ context k3d-local, gọi module platform
├── platform/                   # add-on do Argo CD cài, mỗi thư mục = 1 Application
│   └── nginx-ingress/
├── apps/                       # mỗi thư mục = 1 hệ thống = 1 Application = 1 namespace
│   ├── v3m/                    #   Chart.yaml + values.yaml + values-local.yaml
│   ├── hr-backend/
│   └── questlab/
├── charts/spring-service/      # chart chung cho mọi service (Spring Boot, .NET...)
├── tests/                      # kiểm tra render chart (make test)
└── docs/
```

Đường đi của request:

```
Trình duyệt :8080 (HTTP) / :443 hoặc :8443 (HTTPS)
  -> k3d-local-serverlb :80 / :443 (container Docker, map cổng ra máy)
  -> nginx-ingress-controller            (namespace nginx-ingress; HTTPS được giải mã tại đây)
       Host argocd.localhost   -> svc/argocd-server:443      (namespace argocd)
       Host gateway.localhost  -> svc/gateway-server:80      (namespace v3m)
       Host hr.localhost       -> svc/hr-be:80               (namespace hr-backend)
       Host questlab.localhost -> svc/questlab-service:80    (namespace questlab)
```

Các service còn lại (`app-customer-service`, `sync-data-crm`…) không có Ingress, chỉ gọi được từ trong cluster.

Argo CD đọc `platform/` và `apps/` từ GitHub (`https://github.com/DucHiep2517/deloyment-k3s.git`, nhánh trong biến `repo_revision` của `infra/envs/local/variables.tf`), không đọc từ máy local. Sửa chart hoặc values xong phải **commit + push** thì cluster mới đổi.

## 1. Chuẩn bị (một lần)

```bash
brew install k3d kubectl helm hashicorp/tap/terraform
```

Cài và mở Docker Desktop. Vào *Settings → Resources* cấp RAM cho đủ mọi hệ thống: riêng `v3m` đã dùng khoảng 4.5 GiB (Argo CD, NGINX, 4 pod Spring). Chạy thêm `hr-backend` và `questlab` thì nên cấp **10–12 GiB** (máy có 16 GiB).

Kiểm tra:

```bash
docker info --format '{{.ServerVersion}}'
k3d version
kubectl version --client
terraform version
```

## 2. Dựng nền tảng: `make up`

```bash
make up
```

`make up` làm lần lượt, bước nào đã có thì bỏ qua (chạy lại bao nhiêu lần cũng được):

| Bước | Target | Việc |
|---|---|---|
| 1 | `preflight` | Dừng ngay, trước khi tạo gì, nếu Docker chưa chạy hoặc cổng 8080/443/8443 đang bị chiếm (thường do `dev-cluster` đang chạy) |
| 2 | `registry` | Tạo registry `k3d-registry.localhost` (cổng 5001, chỉ trên `127.0.0.1`), image lưu trong volume Docker `k3d-registry-data` |
| 3 | `ca` | `terraform apply` trong `infra/local-ca`: lần đầu tạo CA local, các lần sau không đổi gì |
| 4 | `cluster` | Chưa có cluster thì tạo từ `k3d/cluster.yaml`, có mà đang dừng thì bật lại; chờ 3 node `Ready` |
| 5 | `platform` | `terraform apply` trong `infra/envs/local`: cài Argo CD, tạo Secret TLS, Secret cluster và ApplicationSet |

Cuối cùng `make up` in địa chỉ Argo CD, lệnh lấy mật khẩu `admin` và đường dẫn cert CA:

```bash
kubectl --context k3d-local -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

`make up` xong là Terraform đã xong, nhưng Argo CD còn cần **khoảng 1–2 phút** để cài NGINX Ingress và các hệ thống. Trong lúc đó `https://argocd.localhost` có thể báo lỗi kết nối/TLS. Theo dõi:

```bash
kubectl --context k3d-local get applications -n argocd -w
```

Image của ứng dụng phải có trong registry thì pod mới chạy được, xem [mục 5.4](#54-ra-phiên-bản-mới-cho-một-service) và [build-docker-image.md](build-docker-image.md). Registry sống qua `make down`, nên chỉ phải push một lần.

Tắt cluster khi không dùng (giải phóng RAM, dữ liệu vẫn giữ), bật lại bằng `make up`:

```bash
k3d cluster stop local
```

Sau khi tắt Docker Desktop đột ngột, ngay sau khi bật lại sẽ thấy nhiều pod `Unknown` hoặc `0/1`. Chạy `make up` (hoặc chờ 1–2 phút), pod tự về `Running`.

### Terraform làm gì

- **`infra/local-ca`**: một CA tự ký (hạn 10 năm), xuất cert ra `infra/local-ca/.local/ca.crt`. State riêng nên `make down` không đụng tới: dựng lại cluster bao nhiêu lần thì CA vẫn vậy, máy chỉ cần tin CA một lần.
- **`infra/modules/platform`** (dùng chung cho mọi môi trường, sau này cả AWS):
  - Argo CD (chart `argo-cd`), kèm Ingress cho UI dùng Secret `argocd-ingress-tls`.
  - Cert cho từng host trong `tls_ingresses`, ký bằng CA, lưu vào Secret `kubernetes.io/tls` (hạn 825 ngày, còn 30 ngày thì `make up` tự cấp lại).
  - **Secret cluster** `in-cluster` (namespace `argocd`): label `environment=local`, annotation `repo_url`, `repo_revision`, `image_registry`. Đây là chỗ Terraform truyền thông tin hạ tầng sang Argo CD.
  - ApplicationSet `platform` và `apps` (chart `argocd-apps`, nội dung ở `infra/modules/platform/applicationsets.yaml`), đọc label/annotation của Secret cluster.
- **`infra/envs/local`**: điền giá trị của môi trường local cho module (registry, host, danh sách host cần HTTPS).

State của Terraform chứa private key của CA và cert: các file `*.tfstate` đã gitignore, **không đưa lên Git**, và `make up` đặt quyền `600` (chỉ chủ máy đọc được). Xem cảnh báo ở [mục 6](#6-https-tls).

### Kiểm tra không cần cluster

```bash
make test   # terraform fmt + terraform test (provider giả lập) + render mọi chart với values-local.yaml
```

## 3. Argo CD UI

Mở <https://argocd.localhost> (hoặc <http://argocd.localhost:8080>), đăng nhập `admin` / mật khẩu ở [mục 2](#2-dựng-nền-tảng-make-up). Tên miền `*.localhost` tự trỏ về `127.0.0.1` nên không cần sửa `/etc/hosts`.

Trình duyệt báo "Not secure" cho tới khi máy tin CA local ([mục 6](#6-https-tls)).

`argocd-server` chỉ phục vụ HTTPS, nên Ingress có annotation `nginx.org/ssl-services: "argocd-server"` để NGINX gọi vào bằng HTTPS (cấu hình trong `infra/modules/platform/argocd.tf`). Port-forward vẫn dùng được:

```bash
kubectl --context k3d-local port-forward svc/argocd-server -n argocd 8081:443   # https://localhost:8081
```

## 4. Môi trường và ApplicationSet

Hai ApplicationSet quét Git (repo và nhánh lấy từ annotation của Secret cluster):

```
platform/<add-on>/   có values-local.yaml  ->  Application <add-on>    ->  namespace <add-on>
apps/<hệ thống>/     có values-local.yaml  ->  Application <hệ thống>  ->  namespace <hệ thống>
```

- Mỗi Application dùng `values.yaml` + `values-local.yaml` của thư mục đó.
- **`values-local.yaml` là "vé" để lên môi trường local**: thư mục không có file này thì không được deploy lên local; xoá file này thì Application bị gỡ (tài nguyên vẫn chạy, xem bên dưới). Sau này môi trường AWS dùng `values-aws-dev.yaml` theo cùng cách.
- `values.yaml` chỉ chứa cấu hình giống nhau ở mọi môi trường (cổng, resources, replica, route nội bộ…). Cái gì khác nhau theo môi trường (host Ingress, TLS, annotation của NGINX, biến môi trường kiểu `ASPNETCORE_ENVIRONMENT`) để ở `values-<môi trường>.yaml`.
- Application `apps` nhận thêm `global.imageRegistry` (annotation `image_registry`), chart `spring-service` ghép thành `k3d-registry.localhost:5001/<image.repository>:<tag>`. Trong `values.yaml` chỉ ghi tên image ngắn.

Sync policy của mọi Application là `automated` + `prune` + `selfHeal`:

- Push lên nhánh Argo CD đọc → Argo CD tự sync (mặc định khoảng 3 phút một lần).
- Sửa tay bằng `kubectl edit/scale/delete` → Argo CD tự trả về như trong Git.

ApplicationSet bật `preserveResourcesOnDeletion: true`: xoá một thư mục (hoặc file `values-local.yaml`) thì Application bị xoá nhưng Deployment/Service **vẫn chạy**, phải tự dọn bằng `kubectl delete namespace <tên>` nếu muốn gỡ hẳn.

Kiểm tra:

```bash
kubectl --context k3d-local get applicationsets,applications -n argocd
kubectl --context k3d-local get pods,svc,ingress -n v3m
```

Thêm add-on cho cluster (metrics-server, Prometheus…): tạo `platform/<add-on>/` giống `platform/nginx-ingress` (`Chart.yaml` khai báo chart gốc làm dependency, `values.yaml`, `values-local.yaml`), commit + push.

## 5. Các hệ thống trong `apps/`

Mỗi **hệ thống** là một thư mục trong `apps/` và là một umbrella chart:

- `Chart.yaml`: danh sách service của hệ thống. Mỗi service là một dependency tới chart chung `charts/spring-service`, **alias = tên service**.
- `values.yaml`: cấu hình chung của từng service, mỗi service một mục trùng alias. Chỉ ghi những gì khác mặc định của chart.
- `values-local.yaml`: cấu hình riêng của môi trường local (và là "vé" lên local).

| Hệ thống | Service (alias) | Công nghệ | Cổng app | Ingress (local) |
|---|---|---|---|---|
| `v3m` | `gateway-server` | Spring Boot (Zuul) | `9095` | `gateway.localhost` |
| | `app-customer-service` | Spring Boot | `9092` | không (nội bộ) |
| | `sync-data-crm` | Spring Boot | `8084` | không (nội bộ) |
| `hr-backend` | `hr-be` | ASP.NET Core 8 | `8080` | `hr.localhost` |
| `questlab` | `questlab-service` | Spring Boot (Java 17) | `8080` | `questlab.localhost` |

Mặc định service là **nội bộ**: chỉ có Deployment + Service. Chỉ cửa vào của mỗi hệ thống mới bật Ingress.

Gọi giữa các service:

- Cùng hệ thống (cùng namespace): `http://<tên service>`, ví dụ `http://sync-data-crm`.
- Khác hệ thống: thêm namespace, `http://<tên service>.<hệ thống>`, ví dụ `http://app-customer-service.v3m`.
- Service lắng nghe cổng 80 (Service chuyển vào `containerPort` của app).

`hr-backend` và `questlab` sẽ báo `ImagePullBackOff` (Application `Degraded`) cho tới khi build image và push vào registry.

### 5.1 Thêm service vào một hệ thống

Ví dụ thêm `order-service` vào `v3m`:

1. Build image và đưa vào registry:

   ```bash
   docker build -t order-service:1.0.0 .
   make push-image IMAGE=order-service:1.0.0
   ```

2. Thêm một dependency vào `apps/v3m/Chart.yaml` (alias = tên service):

   ```yaml
     - name: spring-service
       alias: order-service
       version: ">=0.1.0"
       repository: file://../../charts/spring-service
   ```

3. Thêm một mục cùng tên vào `apps/v3m/values.yaml`. Tối thiểu chỉ cần:

   ```yaml
   order-service:
     image:
       repository: order-service   # tên ngắn, registry do Argo CD ghép vào
       tag: "1.0.0"
     containerPort: 8080           # server.port của app
   ```

4. Commit + push. Khoảng 3 phút sau Argo CD sync Application `v3m` và tạo thêm `order-service`. Muốn có ngay thì xem lệnh ép refresh ở [mục 7](#7-kiểm-tra-nhanh).

Thiếu một trong hai bước 2 và 3 thì service không được tạo. Có mục trong `values.yaml` mà không có dependency thì Helm bỏ qua mục đó, không báo lỗi. Có dependency mà không có mục values thì chart báo lỗi `image.repository là bắt buộc`.

Xem trước YAML sẽ được tạo ra (giống Argo CD render):

```bash
helm dependency update apps/v3m && helm template v3m apps/v3m --namespace v3m \
  -f apps/v3m/values.yaml -f apps/v3m/values-local.yaml \
  --set global.imageRegistry=k3d-registry.localhost:5001
```

Service mới là nội bộ. Chỉ khi nó là cửa vào của hệ thống mới bật Ingress: `ingress.enabled: true` trong `values.yaml`, host trong `values-local.yaml`:

```yaml
# apps/v3m/values-local.yaml
order-service:
  ingress:
    host: order.localhost   # -> http://order.localhost:8080 ; bỏ trống = order-service.localhost
```

Host Ingress phải **khác nhau giữa mọi hệ thống**, vì cả cluster dùng chung một NGINX. Tên service thì được trùng nếu khác hệ thống (khác namespace).

### 5.2 Thêm hệ thống mới

Ví dụ thêm hệ thống `crm`:

1. Tạo `apps/crm/Chart.yaml`:

   ```yaml
   apiVersion: v2
   name: crm
   type: application
   version: 0.1.0
   dependencies:
     - name: spring-service
       alias: crm-service
       version: ">=0.1.0"
       repository: file://../../charts/spring-service
   ```

2. Tạo `apps/crm/values.yaml` với một mục `crm-service:` như ở trên.
3. Tạo `apps/crm/values-local.yaml` (**bắt buộc** để lên môi trường local, không được rỗng), ví dụ host Ingress của cửa vào:

   ```yaml
   crm-service:
     ingress:
       host: crm.localhost
   ```

4. Commit + push. ApplicationSet tự tạo Application `crm` và namespace `crm`. Muốn có ngay thì ép ApplicationSet đọc lại Git:

   ```bash
   kubectl --context k3d-local -n argocd annotate applicationset apps \
     argocd.argoproj.io/application-set-refresh=true --overwrite
   ```

Tên thư mục là tên Application và namespace, nên chỉ dùng chữ thường, số và dấu `-`. Chạy `make test` trước khi push: nó báo hệ thống nào thiếu `values-local.yaml` hoặc không render được.

### 5.3 Service không phải Java (ví dụ .NET)

Chart chung chỉ có một chỗ dành riêng cho Java: biến `JAVA_TOOL_OPTIONS` trong `env` mặc định. Service .NET bỏ biến đó bằng `env: []` trong `values.yaml` và đặt biến theo môi trường ở `values-<môi trường>.yaml`, như `hr-be`:

```yaml
# apps/hr-backend/values.yaml
hr-be:
  containerPort: 8080          # ASP.NET Core 8 mặc định lắng nghe 8080
  env: []

# apps/hr-backend/values-local.yaml
hr-be:
  env:
    - name: ASPNETCORE_ENVIRONMENT
      value: Development
```

Helm **thay hẳn** list chứ không ghép: service Java nào ghi đè `env` thì phải ghi lại `JAVA_TOOL_OPTIONS`, nếu không JVM chỉ dùng 25% RAM limit làm heap.

### 5.4 Ra phiên bản mới cho một service

1. Build image với tag mới, ví dụ `app-customer-service:1.0.1`.
2. `make push-image IMAGE=app-customer-service:1.0.1`
3. Sửa `image.tag` trong mục của service đó, ví dụ mục `app-customer-service` trong `apps/v3m/values.yaml`.
4. Commit + push. Argo CD sẽ rollout.

Không ghi đè cùng một tag: `pullPolicy` là `IfNotPresent`, node đã có tag cũ sẽ không lấy image mới. Xem image đang có trong registry: `curl -s localhost:5001/v2/_catalog`, `curl -s localhost:5001/v2/<image>/tags/list`.

### 5.5 Giá trị mặc định của chart

Ghi đè trong mục của service trong `apps/<hệ thống>/values.yaml` (hoặc `values-<môi trường>.yaml`) nếu cần:

| Key | Mặc định |
|---|---|
| `replicaCount` | `1` |
| `containerPort` | `8080` |
| `image.repository` | Bắt buộc. Tên ngắn; registry lấy từ `global.imageRegistry` do Argo CD truyền vào |
| `resources` | request `100m / 512Mi`, limit `1 CPU / 1Gi` |
| `env` | `JAVA_TOOL_OPTIONS=-XX:MaxRAMPercentage=60.0` |
| `startupProbe` / `readinessProbe` / `livenessProbe` | Tắt. Ví dụ bật với Actuator có sẵn trong `charts/spring-service/values.yaml` |
| `ingress.enabled` | `false` (nội bộ). Bật lên thì `ingress.host` mặc định là `<tên service>.localhost` |
| `ingress.annotations` | `{}`. Annotation của NGINX cho Ingress, ví dụ `nginx.org/ssl-redirect: "false"` |
| `ingress.tls.secretName` | `""` (chỉ HTTP). Đặt tên Secret TLS thì bật HTTPS, xem [mục 6](#6-https-tls) |

Lưu ý:

- Alias là tên của mọi resource, nên chỉ dùng chữ thường, số và dấu `-`. Đổi alias nghĩa là xoá service cũ và tạo service mới.
- Xoá dependency (và mục values) rồi push thì Argo CD xoá service đó khỏi cluster.
- Các service trong cùng hệ thống chung một Application: một service cấu hình sai (không render được) thì cả hệ thống đó báo lỗi và **không service nào** của nó được sync cho tới khi sửa xong. Các hệ thống khác không bị ảnh hưởng.
- 3 node k3d dùng chung RAM của Docker Desktop, dù mỗi node báo có 8 GiB riêng. Kubernetes không chặn khi tổng RAM vượt quá, nên phải tự theo dõi bằng `kubectl top nodes`.

### 5.6 Gọi API qua gateway

Khi gọi một API, đối chiếu 3 chỗ:

| Cần biết | Xem ở đâu |
|---|---|
| Gọi vào host nào | `ingress.host` trong `apps/<hệ thống>/values-local.yaml` (hoặc `kubectl get ingress -A`). v3m: `https://gateway.localhost` |
| Path nào tới service nào | Mục `zuul.routes` trong `application.yml` của `gateway-server` (source `Git3T/BE/gateway-server`), cộng phần ghi đè trong `apps/v3m/values.yaml` (bên dưới) |
| Endpoint, tham số, body | Swagger của từng service (bên dưới) |

**Route.** Route nào không ghi `path` thì Zuul dùng `/<tên route>/**` và **cắt bỏ tiền tố** trước khi chuyển tiếp. Các route đang dùng được trong cluster:

| Gọi qua gateway | Chuyển tới |
|---|---|
| `https://gateway.localhost/app/<path>` | `http://app-customer-service/<path>` |
| `https://gateway.localhost/api/<path>` | `http://app-customer-service/<path>` |
| `https://gateway.localhost/sync-data-crm/<path>` | `http://sync-data-crm/<path>` |
| `https://gateway.localhost/crm/<path>` | `https://hr-hr-backend-uat.mobifi.vn/<path>` (bên ngoài) |

Các route còn lại (`auth`, `file`, `v3m`, `cdp`…) trỏ tới service chưa deploy trong cluster.

**Ghi đè cấu hình gateway.** `application.yml` trong image gateway trỏ theo môi trường cũ (`localhost:9092`, `v3m-...-service`), trong pod gateway không có gì ở đó. `apps/v3m/values.yaml` ghi đè bằng biến `SPRING_APPLICATION_JSON`, Spring Boot ưu tiên biến này hơn `application.yml`, nên không cần build lại image:

```yaml
gateway-server:
  env:
    - name: JAVA_TOOL_OPTIONS              # ghi đè env thì phải ghi lại biến này
      value: "-XX:MaxRAMPercentage=60.0"
    - name: SPRING_APPLICATION_JSON
      value: >-
        {"service":{"gateway":{"authorization":{"url":"http://app-customer-service/auth/check"}}},
        "zuul":{"routes":{"app":{"url":"http://app-customer-service"}, ...}}}
```

- `service.gateway.authorization.url`: gateway gọi URL này để kiểm tra token của mọi request không nằm trong whitelist.
- `zuul.routes.<route>.url`: đích của từng route. Thêm service mới vào gateway thì thêm một route ở đây.

**Đăng nhập.** Path không cần token nằm trong `service.gateway.api.whitelist` của `application.yml` gateway. Các API còn lại cần header `Authorization: Bearer <JWT>`, JWT lấy từ API đăng nhập của customer-service:

```bash
curl -X POST https://gateway.localhost/app/auth/login \
  --cacert infra/local-ca/.local/ca.crt \
  -H 'Content-Type: application/json' \
  -d '{"phone": "<số điện thoại>", "password": "<mật khẩu>"}'
```

Gateway báo lỗi trong **body**, HTTP status vẫn là 200: `{"httpCode":401,"errorCode":"030003","message":"UnAuthorizedException"}` nghĩa là chưa có token hoặc token sai.

**Swagger.** `app-customer-service` và `sync-data-crm` có Swagger UI. Hai service này là nội bộ, nên port-forward về máy rồi mở:

```bash
kubectl --context k3d-local -n v3m port-forward svc/app-customer-service 9092:80   # http://localhost:9092/swagger-ui.html
kubectl --context k3d-local -n v3m port-forward svc/sync-data-crm 8084:80          # http://localhost:8084/swagger-ui.html
```

Trên Swagger UI bấm **Authorize**, nhập `Bearer <JWT>` để gọi các API cần đăng nhập. Path trên Swagger là path của service. Gọi qua gateway thì thêm tiền tố route, ví dụ `/auth/login` thành `/app/auth/login`.

## 6. HTTPS (TLS)

`argocd.localhost` và `gateway.localhost` nhận cả HTTP (cổng 8080) và HTTPS (cổng 443, hoặc 8443):

```
https://gateway.localhost      -> NGINX giải mã TLS (cert trong Secret gateway-tls) -> http://gateway-server:80 -> pod :9095
http://gateway.localhost:8080  -> NGINX                                            -> http://gateway-server:80 -> pod :9095
```

TLS kết thúc ở NGINX, app vẫn chạy HTTP như cũ nên không phải sửa code hay cấu hình app.

**Cert.** Terraform ký cert cho từng host bằng **CA local** (`infra/local-ca`) và tạo Secret trong namespace của hệ thống. Không còn tạo cert bằng `openssl` hay Secret bằng `kubectl`. Danh sách host nằm trong `tls_ingresses` của `infra/envs/local/main.tf`.

**Cho máy tin CA (một lần cho mọi host, kể cả sau khi dựng lại cluster).** Thêm vào keychain của riêng user đang đăng nhập (macOS hỏi mật khẩu):

```bash
security add-trusted-cert -r trustRoot \
  -k ~/Library/Keychains/login.keychain-db infra/local-ca/.local/ca.crt
```

> **Cảnh báo bảo mật.** Máy đã tin CA này thì **ai có private key của CA đều tạo được cert mà máy tin cho bất kỳ tên miền nào** (ngân hàng, GitHub, cổng nội bộ của khách hàng…). Private key nằm trong `infra/local-ca/terraform.tfstate` và `infra/envs/local/terraform.tfstate`.
>
> - Không gửi, không copy hai file này sang máy khác, không đưa lên Git (đã gitignore) hay ổ chia sẻ. Nếu thư mục `~/Documents` đang đồng bộ iCloud hoặc được backup lên dịch vụ ngoài, cân nhắc để repo ở thư mục không đồng bộ.
> - `make up` đặt quyền `600` cho các file state. Kiểm tra: `make test` (mục "quyền 600").
> - Nghi lộ file state: gỡ tin CA (lệnh bên dưới), tạo CA mới (`terraform -chdir=infra/local-ca destroy` rồi `make up`) và báo security@3tit.vn.
> - Không cần trình duyệt tin thì bỏ qua bước này, dùng `curl --cacert` như bên dưới.

Gỡ tin CA:

```bash
security delete-certificate -c "deloyment-k3s local CA" ~/Library/Keychains/login.keychain-db
```

Chưa tin CA thì trình duyệt báo "Not secure" (bấm bỏ qua để vào), còn `curl` cần `--cacert`:

```bash
curl --cacert infra/local-ca/.local/ca.crt https://gateway.localhost/actuator/health
curl --cacert infra/local-ca/.local/ca.crt https://argocd.localhost/api/version   # {"Version":"v3.5.7"}

# Xem cert NGINX đang trả về
openssl s_client -connect localhost:443 -servername gateway.localhost </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

**Bật HTTPS cho cửa vào khác** (ví dụ `hr.localhost`):

1. Thêm một mục vào `tls_ingresses` trong `infra/envs/local/main.tf`:

   ```hcl
   hr = {
     host        = "hr.localhost"
     namespace   = "hr-backend"
     secret_name = "hr-tls"
   }
   ```

2. `make up` (Terraform tạo cert + Secret `hr-tls` trong namespace `hr-backend`).
3. Trong `apps/hr-backend/values-local.yaml`, mục `hr-be.ingress`: thêm `tls.secretName: hr-tls` và annotation `nginx.org/ssl-redirect: "false"` (giữ HTTP 8080 song song), commit + push.

`ssl-redirect: "false"` giữ HTTP 8080 chạy song song. Đổi thành `"true"` thì mọi request HTTP bị chuyển sang `https://<host>`.

## 7. Kiểm tra nhanh

```bash
kubectl config current-context                  # k3d-local (hoặc luôn ghi --context k3d-local)
kubectl get nodes                               # 3 node Ready
kubectl get pods -A | grep -vE 'Running|Completed'   # không còn dòng nào (trừ hệ thống chưa có image)
kubectl get applications -n argocd              # Synced; Healthy (hr-backend, questlab Degraded khi chưa có image)
curl -s -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8080/   # 200
make test                                       # kiểm tra không cần cluster
```

Ép Argo CD đọc lại Git ngay (không chờ chu kỳ 3 phút):

```bash
# Sửa service trong một hệ thống đã có
kubectl -n argocd annotate application v3m \
  argocd.argoproj.io/refresh=hard --overwrite

# Thêm hoặc xoá thư mục (hoặc values-local.yaml) trong apps/ hoặc platform/
kubectl -n argocd annotate applicationset apps \
  argocd.argoproj.io/application-set-refresh=true --overwrite
kubectl -n argocd annotate applicationset platform \
  argocd.argoproj.io/application-set-refresh=true --overwrite
```

## 8. Lỗi thường gặp

| Triệu chứng | Nguyên nhân | Cách xử lý |
|---|---|---|
| `make up` / `make down` báo `không kết nối được Docker` | Docker Desktop chưa chạy. `make down` cố ý không xoá gì trong trường hợp này | `open -a Docker`, chờ vài giây rồi chạy lại |
| `make up` báo `Cảnh báo: registry đang mở ra ngoài localhost` | Registry tạo bằng bản Makefile cũ (mở trên `0.0.0.0`) | `make down && k3d registry delete k3d-registry.localhost && make up` (image giữ trong volume) |
| `make up` báo `cổng ... đang bị chiếm` | `dev-cluster` (hoặc tiến trình khác) đang giữ cổng 8080/443/8443 | `k3d cluster stop dev-cluster`, hoặc `lsof -nP -iTCP:<cổng> -sTCP:LISTEN` rồi tắt tiến trình đó |
| `make up` báo `Cảnh báo: commit hiện tại ... chưa có trên origin/...` | Commit chưa push, Argo CD đọc GitHub nên không thấy | `git push`, rồi chờ hoặc ép refresh (mục 7) |
| `connection to the server 0.0.0.0:<port> was refused` | Docker Desktop hoặc cluster đang tắt | `open -a Docker`, rồi `make up` |
| `Cannot connect to the Docker daemon` | Docker Desktop chưa chạy | `open -a Docker`, chờ vài giây |
| Bấm mở Docker Desktop không hiện cửa sổ, nhưng `docker info` vẫn chạy | Giao diện đã tắt, engine vẫn chạy ngầm | `open -a "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app" --args --reason=open-tray --name=dashboard`, hoặc `docker desktop restart` (cluster dừng khoảng 1 phút rồi tự chạy lại) |
| Agent restart liên tục sau khi bật cluster, log `failed to find interface with specified node ip` | Docker đổi IP của 2 agent khi bật cùng lúc | Thường tự hết sau vài lần restart (`make up` chờ sẵn). Nếu không: `docker stop k3d-local-agent-0 k3d-local-agent-1`, rồi `docker start k3d-local-agent-0`, sau đó `docker start k3d-local-agent-1` |
| `https://argocd.localhost` lỗi kết nối/TLS ngay sau `make up` | Argo CD chưa cài xong NGINX Ingress | Chờ 1–2 phút, xem `kubectl get applications -n argocd` |
| kubectl trỏ nhầm cluster | Context khác đang được chọn | `kubectl config use-context k3d-local` |
| Pod `ErrImagePull` / `ImagePullBackOff` | Image chưa có trong registry, hoặc tag trong `values.yaml` sai | `make push-image IMAGE=<tên>:<tag>`, đối chiếu với `curl -s localhost:5001/v2/<tên>/tags/list` |
| Pod restart liên tục, `OOMKilled` | Thiếu RAM | Tăng RAM cho Docker Desktop; xem `resources` và `JAVA_TOOL_OPTIONS` trong `values.yaml` |
| Hệ thống mới không có Application | Thiếu (hoặc rỗng) `values-local.yaml`, hoặc chưa push | `make test`; push; ép ApplicationSet refresh (mục 7) |
| Application báo `image.repository là bắt buộc` | Có dependency trong `Chart.yaml` mà thiếu mục cùng tên trong `values.yaml` (thường do gõ sai alias) | Đối chiếu alias với tên mục trong `values.yaml` |
| `https://gateway.localhost` lỗi handshake (`unrecognized name`, `SSL_ERROR...`) | Ingress chưa có `tls`, hoặc thiếu Secret `gateway-tls` (ví dụ sau khi xoá namespace `v3m`) | `make up` (Terraform tạo lại Secret); kiểm tra `kubectl -n v3m get secret gateway-tls` |
| `curl` báo `self-signed certificate in certificate chain` | Máy chưa tin CA local | `curl --cacert infra/local-ca/.local/ca.crt ...`, hoặc cho macOS tin CA ([mục 6](#6-https-tls)) |
| Gọi qua gateway trả 500 `Connect to localhost:9092 ... Connection refused` | Route của gateway còn trỏ theo môi trường cũ | Kiểm tra `SPRING_APPLICATION_JSON` của `gateway-server` trong `apps/v3m/values.yaml` ([mục 5.6](#56-gọi-api-qua-gateway)) |
| `argocd.localhost:8080` trả 502 | `argocd-server` chưa Ready | `kubectl -n argocd get pods` |
| Mở `http://argocd.localhost` (không cổng) báo không kết nối được | Cổng 80 của máy không map vào cluster | Dùng `https://argocd.localhost` hoặc `http://argocd.localhost:8080` |
| Application `OutOfSync` mãi không đổi | Commit chưa push lên GitHub | `git push`, rồi ép refresh (mục 7) |

## 9. `dev-cluster` (đóng băng)

`dev-cluster` là cluster k3d cũ (dựng tay theo phiên bản trước của tài liệu này). Nó được **đóng băng làm dự phòng**: ApplicationSet `apps` của nó đọc tag Git `dev-cluster-last` (commit `6edea8d`) thay vì `main`, nên chạy được mãi như ở commit đó và **không nhận thay đổi mới** của repo.

- Chỉ chạy một trong hai cluster mỗi lúc (trùng cổng 8080/443/8443, không đủ RAM):

  ```bash
  k3d cluster stop local && k3d cluster start dev-cluster    # sang dev-cluster (context k3d-dev-cluster)
  k3d cluster stop dev-cluster && make up                    # về local
  ```

- Image của `dev-cluster` vẫn nạp bằng `k3d image import <image>:<tag> -c dev-cluster` (nó không dùng registry).
- HTTPS của `dev-cluster` dùng cert tự ký cũ trong `certs/` (Secret tạo bằng `kubectl`).
- Lỡ tay trỏ ApplicationSet của `dev-cluster` về `main` thì nó sẽ prune theo `main` (mất Ingress của gateway, `hr-be` mất biến môi trường). Trỏ lại tag:

  ```bash
  git show dev-cluster-last:argocd/apps-appset.yaml \
    | sed -e 's/revision: main/revision: dev-cluster-last/' -e 's/targetRevision: main/targetRevision: dev-cluster-last/' \
    | kubectl --context k3d-dev-cluster apply -f -
  ```

- Hướng dẫn đầy đủ của cách dựng cũ: `git show dev-cluster-last:docs/k3d-argocd-setup.md`.

## 10. Xoá cluster

```bash
make down
```

Xoá cluster `local` (Argo CD, các app) và state Terraform của `infra/envs/local`. **Giữ** registry cùng image và CA local, nên `make up` dựng lại được ngay. Muốn xoá hẳn cả registry và CA:

```bash
k3d registry delete k3d-registry.localhost && docker volume rm k3d-registry-data
terraform -chdir=infra/local-ca destroy
security delete-certificate -c "deloyment-k3s local CA" ~/Library/Keychains/login.keychain-db   # nếu đã tin CA
```

`make up` lần sau tạo CA mới; muốn trình duyệt tin thì phải thêm lại vào keychain.
