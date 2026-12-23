# Môi trường local: cluster k3d "local" (tạo bằng make cluster từ k3d/cluster.yaml).
# Lớp nền dùng chung với AWS nằm ở module platform; ở đây chỉ điền giá trị của local.

# CA local ở root riêng (infra/local-ca), state riêng nên sống qua make down
data "terraform_remote_state" "ca" {
  backend = "local"
  config = {
    path = "${path.module}/../../local-ca/terraform.tfstate"
  }
}

module "platform" {
  source = "../../modules/platform"

  environment   = "local"
  repo_url      = var.repo_url
  repo_revision = var.repo_revision

  # Registry k3d nhìn từ trong cluster (từ máy push vào localhost:5001)
  image_registry = "k3d-registry.localhost:5001"
  argocd_host    = "argocd.localhost"

  tls_ca = {
    cert_pem        = data.terraform_remote_state.ca.outputs.ca_cert_pem
    private_key_pem = data.terraform_remote_state.ca.outputs.ca_private_key_pem
  }

  # Thêm HTTPS cho một host: thêm một mục ở đây + ingress.tls.secretName trong values-local.yaml của hệ thống
  tls_ingresses = {
    argocd = {
      host        = "argocd.localhost"
      namespace   = "argocd"
      secret_name = "argocd-ingress-tls"
    }
    gateway = {
      host        = "gateway.localhost"
      namespace   = "v3m"
      secret_name = "gateway-tls"
    }
  }
}
