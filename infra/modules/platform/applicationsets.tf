# ApplicationSet platform + apps, cài bằng chart argocd-apps.
# Không dùng kubernetes_manifest: nó cần CRD ApplicationSet có sẵn lúc plan, cluster mới thì chưa có.
resource "helm_release" "argocd_apps" {
  name       = "argocd-apps"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version
  namespace  = kubernetes_namespace_v1.this["argocd"].metadata[0].name

  values = [file("${path.module}/applicationsets.yaml")]

  # Cần CRD của Argo CD
  depends_on = [helm_release.argocd]
}
