variable "region" {
  description = "AWS region for all resources."
  type        = string
  default     = "eu-central-1"
}

variable "github_repository" {
  description = "GitHub repository (owner/name) whose workflows may assume the CI role."
  type        = string
  default     = "erencivril/paywall-lab-platform"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name and must not contain wildcards."
  }
}

variable "github_branch" {
  description = "The only branch whose workflows may assume the CI role."
  type        = string
  default     = "main"

  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]+$", var.github_branch))
    error_message = "github_branch must be a plain branch name without wildcards."
  }
}

variable "ecr_repository_name" {
  description = "Name of the ECR repository for the paywall-lab image."
  type        = string
  default     = "paywall-lab"
}

variable "ecr_keep_tagged_images" {
  description = "How many tagged images the lifecycle policy keeps."
  type        = number
  default     = 30

  validation {
    condition     = var.ecr_keep_tagged_images >= 5
    error_message = "Keep at least 5 tagged images so a rollback is possible."
  }
}

variable "state_bucket_name" {
  description = "Name of the Terraform state bucket. Null means paywall-lab-platform-tfstate-<account id>."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default = {
    project    = "paywall-lab-platform"
    managed-by = "terraform"
  }
}
