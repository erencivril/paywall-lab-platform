#!/usr/bin/env bash
# Proves that the terraform tests in infra/aws can fail. Each mutation breaks
# one security property in a temporary copy of the module; `terraform test`
# must then fail. If a test still passes, the test does not protect anything.
set -uo pipefail

SRC="$(cd "$(dirname "$0")/../infra/aws" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# One shared provider cache, so the AWS provider is downloaded once and not
# once per mutation.
export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-$work/plugins}"
mkdir -p "$TF_PLUGIN_CACHE_DIR"

killed=0
survived=0

mutate() { # name, file, sed expression
  local name="$1" file="$2" expr="$3"
  rm -rf "$work/m"
  mkdir "$work/m"
  (cd "$SRC" && tar --exclude=.terraform -cf - .) | tar -xf - -C "$work/m"
  sed -i "$expr" "$work/m/$file"
  if cmp -s "$SRC/$file" "$work/m/$file"; then
    echo "BROKEN MUTATION $name: the sed expression changed nothing"
    exit 2
  fi
  (cd "$work/m" && terraform init -backend=false -input=false >/dev/null 2>&1)
  if (cd "$work/m" && terraform test -no-color >"$work/out.txt" 2>&1); then
    echo "SURVIVED $name"
    survived=$((survived + 1))
  else
    echo "KILLED   $name ($(grep -c '\.\.\. fail' "$work/out.txt") failing run blocks)"
    killed=$((killed + 1))
  fi
}

mutate "ECR tags made mutable" ecr.tf 's/"IMMUTABLE"/"MUTABLE"/'
mutate "ECR scan on push turned off" ecr.tf 's/scan_on_push = true/scan_on_push = false/'
mutate "state bucket allows public policies" state_bucket.tf 's/block_public_policy     = true/block_public_policy     = false/'
mutate "state versioning suspended" state_bucket.tf 's/status = "Enabled"/status = "Suspended"/'
# shellcheck disable=SC2016 # the ${...} is Terraform syntax that sed must match literally
mutate "OIDC subject opened to every branch" main.tf 's#ref:refs/heads/${var.github_branch}#ref:refs/heads/*#'
mutate "CI role gets a wildcard action" github_oidc.tf 's/Action   = \["ecr:GetAuthorizationToken"\]/Action   = ["ecr:*"]/'

echo "mutations killed: $killed, survived: $survived"
[ "$survived" -eq 0 ]
