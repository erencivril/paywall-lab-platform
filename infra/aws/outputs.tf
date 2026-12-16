output "ecr_repository_url" {
  description = "Push the image here."
  value       = aws_ecr_repository.app.repository_url
}

output "state_bucket" {
  description = "Bucket for Terraform state."
  value       = aws_s3_bucket.state.id
}

output "github_actions_role_arn" {
  description = "Role for aws-actions/configure-aws-credentials (role-to-assume)."
  value       = aws_iam_role.github_actions.arn
}

output "oidc_subject" {
  description = "The only token subject that can assume the role."
  value       = local.oidc_subject
}
