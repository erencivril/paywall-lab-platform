# 5. Mocked provider for the AWS module

Status: accepted

## Context

There is no AWS account behind this repository, and CI must not need credentials. The AWS module should still be tested, because its value is in its security properties.

## Decision

Test `infra/aws` with `terraform test` and `mock_provider "aws"` (Terraform 1.7 and later), plus `terraform validate`, tflint with the AWS ruleset and a Trivy config scan.

## What the tests check

Immutable ECR tags, scan on push, KMS encryption, lifecycle rules, S3 public access block, versioning, KMS encryption, a TLS-only bucket policy, an OIDC trust policy that only accepts `repo:erencivril/paywall-lab-platform:ref:refs/heads/main` with `StringEquals` and no wildcard, a CI role policy with no wildcard action and no wildcard resource except `ecr:GetAuthorizationToken`, and input validation that rejects wildcards. `scripts/terraform-test-mutations.sh` breaks six of these properties on purpose and requires the tests to fail each time.

## What the tests do not check

They test what the configuration asks for. They do not test what AWS accepts: IAM syntax errors, name collisions, service limits and API behaviour only show up in a real `plan` and `apply`. The module has never been applied to a real account.

## Why not LocalStack

LocalStack would exercise more of the provider code path, but IAM and OIDC behaviour in the free edition differs from AWS and recent versions ask for an auth token. Mocks give faster, deterministic tests with no extra service, and the limitation is stated plainly instead of hidden behind an emulator.
