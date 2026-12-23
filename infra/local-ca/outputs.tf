# infra/envs/local đọc hai output này qua terraform_remote_state để ký cert cho từng host
output "ca_cert_pem" {
  description = "Cert CA (PEM)"
  value       = tls_self_signed_cert.ca.cert_pem
}

output "ca_private_key_pem" {
  description = "Private key của CA (PEM)"
  value       = tls_private_key.ca.private_key_pem
  sensitive   = true
}

output "ca_cert_file" {
  description = "Đường dẫn file cert CA"
  value       = abspath(local_file.ca_cert.filename)
}
