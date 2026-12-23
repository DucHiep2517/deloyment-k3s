output "argocd_url" {
  description = "Giao diện Argo CD"
  value       = module.platform.argocd_url
}

output "ca_cert_file" {
  description = "Cert CA local: curl --cacert <file>, hoặc thêm vào Keychain để trình duyệt tin"
  value       = data.terraform_remote_state.ca.outputs.ca_cert_file
}
