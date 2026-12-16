# 4. Local state for the cluster module, S3 for the AWS module

Status: accepted

## Context

Terraform state is the record of what Terraform manages. A shared backend is needed when several people or pipelines apply the same infrastructure.

## Decision

- `infra/cluster` uses the default local backend. It only ever manages a kind cluster that is created and deleted in the same CI run or on one laptop.
- `infra/aws` is written so its state can move to the S3 bucket it creates (versioned, encrypted, locked with `use_lockfile`). The first apply has to use local state, because the bucket does not exist yet. README shows the backend block to use afterwards.

## Why

Remote state for a throwaway cluster adds a bucket, credentials and a lock for no benefit. For real infrastructure it is required: local state on one laptop is lost with the laptop, cannot be locked and is not shared.

## Consequences

- The cluster state file contains the generated passwords in plain text, because `kubernetes_secret_v1` stores the values. This is acceptable for a throwaway cluster and is not acceptable for a real one. A real setup would use an external secret store (External Secrets, SOPS or a cloud secret manager) so the values never pass through Terraform.
- `terraform apply` in CI is followed by `terraform plan -detailed-exitcode`. Exit code 0 shows there is no drift right after apply.
- The S3 lock file (`use_lockfile`) needs Terraform 1.10 or later, so `required_version` is `>= 1.10.0`. No DynamoDB table is used.
