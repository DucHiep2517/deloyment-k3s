# deloyment-k3s

Một nơi khai báo toàn bộ hạ tầng và triển khai của các hệ thống: cluster, add-on và ứng dụng trên Kubernetes.
Hiện chạy trên cluster k3d ở máy local; giai đoạn sau thêm môi trường AWS (EKS) dùng lại cùng cấu trúc.

- **Terraform** (`infra/`): CA local, cài Argo CD, Secret TLS, thông tin cluster cho Argo CD.
- **Argo CD** đọc repo này trên GitHub và deploy add-on (`platform/`) cùng các hệ thống (`apps/`, Helm chart).

```bash
make up      # dựng (hoặc bật lại) toàn bộ trên k3d: registry, CA, cluster "local", Argo CD, các hệ thống
make test    # kiểm tra Terraform và render chart, không cần cluster
make down    # xoá cluster "local" (giữ registry, image và CA)
```

Tài liệu:

- [docs/k3d-argocd-setup.md](docs/k3d-argocd-setup.md): dựng nền tảng, thêm service/hệ thống, HTTPS, lỗi thường gặp.
- [docs/build-docker-image.md](docs/build-docker-image.md): build image và đưa vào registry local.
- [docs/superpowers/specs/2026-12-23-terraform-local-platform-design.md](docs/superpowers/specs/2026-12-23-terraform-local-platform-design.md): thiết kế (giai đoạn local và khung giai đoạn AWS).
