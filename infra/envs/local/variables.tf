variable "repo_url" {
  description = "Repo Git Argo CD đọc platform/ và apps/"
  type        = string
  default     = "https://github.com/DucHiep2517/deloyment-k3s.git"
}

# Makefile đọc giá trị mặc định này để cảnh báo commit chưa push: giữ dạng default = "<nhánh>"
variable "repo_revision" {
  description = "Nhánh Argo CD đọc. Đổi về main sau khi merge nhánh terraform-local"
  type        = string
  default     = "terraform-local"
}
