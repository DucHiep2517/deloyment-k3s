# Chạy: terraform -chdir=infra/modules/platform test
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
