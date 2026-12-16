data "aws_caller_identity" "current" {}

locals {
  account_id        = data.aws_caller_identity.current.account_id
  state_bucket_name = coalesce(var.state_bucket_name, "paywall-lab-platform-tfstate-${local.account_id}")
  oidc_subject      = "repo:${var.github_repository}:ref:refs/heads/${var.github_branch}"
}

# One customer-managed key for both the image repository and the state bucket.
resource "aws_kms_key" "platform" {
  description             = "paywall-lab-platform: ECR images and Terraform state"
  enable_key_rotation     = true
  deletion_window_in_days = 14
}

resource "aws_kms_alias" "platform" {
  name          = "alias/paywall-lab-platform"
  target_key_id = aws_kms_key.platform.key_id
}
