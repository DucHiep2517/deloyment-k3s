# CA local dùng để ký cert HTTPS cho các host *.localhost của cluster k3d "local".
# Root Terraform riêng, state riêng (infra/local-ca/terraform.tfstate, đã gitignore):
# make down không đụng tới nên dựng lại cluster bao nhiêu lần thì CA vẫn giữ nguyên,
# macOS chỉ cần tin CA một lần. State chứa private key của CA: không đưa lên Git.

resource "tls_private_key" "ca" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem = tls_private_key.ca.private_key_pem

  subject {
    common_name  = "deloyment-k3s local CA"
    organization = "deloyment-k3s"
  }

  is_ca_certificate     = true
  validity_period_hours = 87600 # 10 năm

  allowed_uses = [
    "cert_signing",
    "crl_signing",
    "digital_signature",
  ]
}

# Cert CA (không có private key) để curl --cacert hoặc thêm vào Keychain của macOS
resource "local_file" "ca_cert" {
  filename        = "${path.module}/.local/ca.crt"
  content         = tls_self_signed_cert.ca.cert_pem
  file_permission = "0644"
}
