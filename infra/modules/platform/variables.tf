variable "environment" {
  description = "Tên môi trường. Argo CD chỉ deploy thư mục platform/*, apps/* có values-<environment>.yaml"
  type        = string
}

variable "repo_url" {
  description = "Repo Git Argo CD đọc platform/ và apps/"
  type        = string
}

variable "repo_revision" {
  description = "Nhánh/tag Argo CD đọc"
  type        = string
}

variable "image_registry" {
  description = "Registry chứa image ứng dụng, nhìn từ trong cluster (local: k3d-registry.localhost:5001, AWS: ECR)"
  type        = string
}

variable "argocd_host" {
  description = "Host của giao diện Argo CD"
  type        = string
}

variable "argocd_chart_version" {
  description = "Phiên bản chart argo-cd (10.11.7 = Argo CD v3.5.7)"
  type        = string
  default     = "10.11.7"
}

variable "argocd_apps_chart_version" {
  description = "Phiên bản chart argocd-apps (tạo ApplicationSet)"
  type        = string
  default     = "2.0.10"
}

variable "tls_ingresses" {
  description = "Host cần cert HTTPS ký bằng tls_ca: host, namespace và tên Secret kubernetes.io/tls. Để trống = không tạo cert"
  type = map(object({
    host        = string
    namespace   = string
    secret_name = string
  }))
  default = {}
}

variable "tls_ca" {
  description = "CA ký cert cho tls_ingresses (PEM). Bắt buộc khi tls_ingresses có giá trị"
  type = object({
    cert_pem        = string
    private_key_pem = string
  })
  default   = null
  sensitive = true

  validation {
    condition     = length(var.tls_ingresses) == 0 || var.tls_ca != null
    error_message = "tls_ca là bắt buộc khi tls_ingresses có giá trị."
  }
}
