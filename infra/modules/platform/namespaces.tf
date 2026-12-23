# Namespace argocd và các namespace chứa Secret TLS (vd. v3m).
# Application của Argo CD vẫn để CreateNamespace=true: namespace có sẵn thì Argo CD dùng luôn.
resource "kubernetes_namespace_v1" "this" {
  for_each = toset(concat(["argocd"], [for t in values(var.tls_ingresses) : t.namespace]))

  metadata {
    name = each.key
  }
}
