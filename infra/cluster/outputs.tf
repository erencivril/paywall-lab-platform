output "application_name" {
  description = "Name of the Argo CD Application."
  value       = local.app_name
}

output "namespace" {
  description = "Namespace the app is deployed to."
  value       = local.namespace
}

output "argocd_namespace" {
  description = "Namespace Argo CD runs in."
  value       = helm_release.argocd.namespace
}
