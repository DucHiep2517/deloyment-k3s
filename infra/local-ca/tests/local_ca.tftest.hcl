# Chạy: terraform -chdir=infra/local-ca test
mock_provider "tls" {}
mock_provider "local" {}

run "ca_is_long_lived_signing_cert" {
  command = plan

  assert {
    condition     = tls_self_signed_cert.ca.is_ca_certificate == true
    error_message = "CA phải là cert CA"
  }

  assert {
    condition     = tls_self_signed_cert.ca.validity_period_hours == 87600
    error_message = "CA có hạn 10 năm"
  }

  assert {
    condition     = contains(tls_self_signed_cert.ca.allowed_uses, "cert_signing")
    error_message = "CA phải ký được cert"
  }

  assert {
    condition     = endswith(local_file.ca_cert.filename, ".local/ca.crt")
    error_message = "Cert CA xuất ra .local/ca.crt"
  }
}
