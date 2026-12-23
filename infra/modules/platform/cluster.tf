# GitOps Bridge: Secret khai báo cluster cho Argo CD, mang thông tin hạ tầng.
# ApplicationSet đọc label/annotation của Secret này (xem applicationsets.yaml),
# nên đổi môi trường hay thêm thông tin hạ tầng không phải sửa ApplicationSet.
resource "kubernetes_secret_v1" "cluster" {
  metadata {
    name      = "in-cluster"
    namespace = kubernetes_namespace_v1.this["argocd"].metadata[0].name

    labels = {
      "argocd.argoproj.io/secret-type" = "cluster"
      environment                      = var.environment
    }

    annotations = {
      repo_url       = var.repo_url
      repo_revision  = var.repo_revision
      image_registry = var.image_registry
    }
  }

  data = {
    name   = "in-cluster"
    server = "https://kubernetes.default.svc"
    config = jsonencode({ tlsClientConfig = { insecure = false } })
  }
}
