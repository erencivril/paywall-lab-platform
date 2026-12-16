# These tests run against a mocked AWS provider. They need no account and no
# credentials, and they never create anything. They check what the
# configuration asks AWS to create, not what AWS would do with it.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  # Policies are checked as JSON, so the mocked ARNs have to look like ARNs.
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  mock_resource "aws_ecr_repository" {
    defaults = {
      arn            = "arn:aws:ecr:eu-central-1:123456789012:repository/paywall-lab"
      repository_url = "123456789012.dkr.ecr.eu-central-1.amazonaws.com/paywall-lab"
    }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::paywall-lab-platform-tfstate-123456789012"
    }
  }

  mock_resource "aws_kms_key" {
    defaults = {
      arn = "arn:aws:kms:eu-central-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    }
  }
}

run "ecr_repository_is_hardened" {
  command = apply

  assert {
    condition     = aws_ecr_repository.app.image_tag_mutability == "IMMUTABLE"
    error_message = "ECR tags must be immutable, so a tag always means the same image."
  }

  assert {
    condition     = aws_ecr_repository.app.image_scanning_configuration[0].scan_on_push == true
    error_message = "ECR must scan images on push."
  }

  assert {
    condition     = aws_ecr_repository.app.encryption_configuration[0].encryption_type == "KMS"
    error_message = "ECR images must be encrypted with a KMS key."
  }
}

run "ecr_lifecycle_policy_expires_old_images" {
  command = apply

  assert {
    condition     = length(jsondecode(aws_ecr_lifecycle_policy.app.policy).rules) == 2
    error_message = "Expected one rule for untagged images and one for tagged images."
  }

  assert {
    condition     = jsondecode(aws_ecr_lifecycle_policy.app.policy).rules[0].selection.tagStatus == "untagged"
    error_message = "The first rule must clean up untagged images."
  }

  assert {
    condition     = jsondecode(aws_ecr_lifecycle_policy.app.policy).rules[1].selection.countNumber == 30
    error_message = "The second rule must keep the newest 30 tagged images by default."
  }
}

run "state_bucket_blocks_public_access" {
  command = apply

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.state.block_public_acls,
      aws_s3_bucket_public_access_block.state.block_public_policy,
      aws_s3_bucket_public_access_block.state.ignore_public_acls,
      aws_s3_bucket_public_access_block.state.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be on."
  }
}

run "state_bucket_is_versioned_and_encrypted" {
  command = apply

  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be on, so an earlier state file can be restored."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.state.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms"
    error_message = "State must be encrypted with KMS."
  }

  assert {
    condition     = aws_kms_key.platform.enable_key_rotation == true
    error_message = "The KMS key must rotate."
  }
}

run "state_bucket_requires_tls" {
  command = apply

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.state.policy).Statement[0].Effect == "Deny"
    error_message = "The bucket policy must deny something."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.state.policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false"
    error_message = "The bucket policy must deny requests that do not use TLS."
  }
}

run "state_bucket_name_includes_the_account" {
  command = apply

  assert {
    condition     = aws_s3_bucket.state.bucket == "paywall-lab-platform-tfstate-123456789012"
    error_message = "The default bucket name must include the account id."
  }
}

run "oidc_trust_is_limited_to_main_of_this_repository" {
  command = apply

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:erencivril/paywall-lab-platform:ref:refs/heads/main"
    error_message = "The role must only trust repo:erencivril/paywall-lab-platform:ref:refs/heads/main."
  }

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The audience must be sts.amazonaws.com."
  }

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Action == "sts:AssumeRoleWithWebIdentity"
    error_message = "Only web identity federation may assume the role."
  }

  assert {
    condition     = !strcontains(jsonencode(jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition), "*")
    error_message = "The trust conditions must not contain a wildcard."
  }
}

run "oidc_trust_has_no_stringlike_condition" {
  command = apply

  assert {
    condition     = !contains(keys(jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition), "StringLike")
    error_message = "StringLike would allow patterns. Use StringEquals only."
  }
}

run "ci_role_policy_is_least_privilege" {
  command = apply

  # Every statement except ecr:GetAuthorizationToken names concrete resources.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.github_actions.policy).Statement :
      s.Resource != "*" if s.Sid != "EcrLogin"
    ])
    error_message = "Only the ECR login statement may use Resource *."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.github_actions.policy).Statement :
      !contains(flatten([s.Action]), "*") && alltrue([for a in flatten([s.Action]) : !endswith(a, ":*")])
    ])
    error_message = "No statement may use a wildcard action."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.github_actions.policy).Statement :
      s.Effect == "Allow"
    ])
    error_message = "The role policy only grants. Denials belong in the bucket policy."
  }
}

run "another_repository_changes_the_trusted_subject" {
  command = apply

  variables {
    github_repository = "someone-else/another-repo"
    github_branch     = "release"
  }

  assert {
    condition     = output.oidc_subject == "repo:someone-else/another-repo:ref:refs/heads/release"
    error_message = "The subject must follow the variables."
  }
}

run "wildcard_in_repository_is_rejected" {
  command = plan

  variables {
    github_repository = "erencivril/*"
  }

  expect_failures = [var.github_repository]
}

run "wildcard_in_branch_is_rejected" {
  command = plan

  variables {
    github_branch = "*"
  }

  expect_failures = [var.github_branch]
}

run "too_few_kept_images_is_rejected" {
  command = plan

  variables {
    ecr_keep_tagged_images = 1
  }

  expect_failures = [var.ecr_keep_tagged_images]
}
