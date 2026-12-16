variable "kubeconfig_path" {
  description = "Path to the kubeconfig that points at the kind cluster."
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "kubeconfig context of the kind cluster."
  type        = string
  default     = "kind-paywall"
}

variable "argocd_chart_version" {
  description = "Version of the argo-cd Helm chart (from https://argoproj.github.io/argo-helm)."
  type        = string
  default     = "10.20.12"
}

variable "argocd_apps_chart_version" {
  description = "Version of the argocd-apps Helm chart, which renders the Application resource."
  type        = string
  default     = "2.0.10"
}

variable "repo_url" {
  description = "Git repository Argo CD watches."
  type        = string
  default     = "https://github.com/erencivril/paywall-lab-platform.git"
}

variable "target_revision" {
  description = "Branch, tag or commit SHA Argo CD deploys. CI passes the commit under test."
  type        = string
  default     = "main"
}

variable "environment" {
  description = "Which overlay under deploy/overlays to deploy."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "reconciliation_timeout" {
  description = "How often Argo CD checks git for changes. The chart default is 120s."
  type        = string
  default     = "30s"
}

variable "install_metrics_server" {
  description = "Install metrics-server (kubectl top, HorizontalPodAutoscaler)."
  type        = bool
  default     = true
}

variable "metrics_server_chart_version" {
  description = "Version of the metrics-server Helm chart."
  type        = string
  default     = "3.14.0"
}
