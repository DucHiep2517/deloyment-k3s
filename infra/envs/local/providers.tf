# Trỏ vào cluster k3d "local" (context do k3d tạo khi make cluster)
locals {
  kubeconfig = {
    config_path    = pathexpand("~/.kube/config")
    config_context = "k3d-local"
  }
}

provider "kubernetes" {
  config_path    = local.kubeconfig.config_path
  config_context = local.kubeconfig.config_context
}

provider "helm" {
  kubernetes = {
    config_path    = local.kubeconfig.config_path
    config_context = local.kubeconfig.config_context
  }
}
