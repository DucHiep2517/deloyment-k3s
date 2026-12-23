# Mỗi host trong tls_ingresses: một cert ký bằng tls_ca, lưu vào Secret kubernetes.io/tls.
resource "tls_private_key" "leaf" {
  for_each = var.tls_ingresses

  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_cert_request" "leaf" {
  for_each = var.tls_ingresses

  private_key_pem = tls_private_key.leaf[each.key].private_key_pem
  dns_names       = [each.value.host]

  subject {
    common_name = each.value.host
  }
}

resource "tls_locally_signed_cert" "leaf" {
  for_each = var.tls_ingresses

  cert_request_pem   = tls_cert_request.leaf[each.key].cert_request_pem
  ca_cert_pem        = var.tls_ca.cert_pem
  ca_private_key_pem = var.tls_ca.private_key_pem

  # 825 ngày: hạn tối đa macOS chấp nhận cho cert được tin. Còn 30 ngày thì apply sẽ cấp cert mới.
  validity_period_hours = 19800
  early_renewal_hours   = 720

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]
}

resource "kubernetes_secret_v1" "tls" {
  for_each = var.tls_ingresses

  metadata {
    name      = each.value.secret_name
    namespace = kubernetes_namespace_v1.this[each.value.namespace].metadata[0].name
  }

  type = "kubernetes.io/tls"

  data = {
    "tls.crt" = tls_locally_signed_cert.leaf[each.key].cert_pem
    "tls.key" = tls_private_key.leaf[each.key].private_key_pem
  }
}
