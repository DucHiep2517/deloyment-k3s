# Argo CD cài bằng chart argo-cd. Release tên "argocd" để Service là argocd-server.
resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = kubernetes_namespace_v1.this["argocd"].metadata[0].name
  create_namespace = false

  values = [yamlencode({
    global = {
      domain = var.argocd_host
    }

    # argocd-server giữ TLS (không bật server.insecure): NGINX gọi vào bằng HTTPS
    server = {
      ingress = {
        enabled          = true
        ingressClassName = "nginx"
        annotations = {
          "nginx.org/ssl-services"    = "argocd-server"
          "nginx.org/proxy-buffering" = "false" # UI nhận trạng thái app qua stream
          "nginx.org/ssl-redirect"    = "false" # giữ http://<host>:8080 song song HTTPS
        }
        # tls = true sẽ dùng Secret argocd-server-tls, tên Argo CD dành cho cert riêng của argocd-server.
        # Cert của Ingress để ở Secret argocd-ingress-tls qua extraTls.
        tls = false
        extraTls = [{
          hosts      = [var.argocd_host]
          secretName = "argocd-ingress-tls"
        }]
      }
    }
  })]
}
