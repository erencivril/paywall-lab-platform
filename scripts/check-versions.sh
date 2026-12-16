#!/usr/bin/env bash
# The dev overlay must deploy the image built from the paywall-lab commit in
# app-ref.txt. The e2e workflow runs that commit's tests against that image,
# so the two must not drift apart.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ref="$(tr -d '[:space:]' <"$root/app-ref.txt")"
tag="$(sed -n 's/^ *newTag: *//p' "$root/deploy/overlays/dev/kustomization.yaml")"

if ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
  echo "app-ref.txt must hold a full 40 character commit SHA, found: $ref"
  exit 1
fi
if [ "$tag" != "sha-${ref:0:12}" ]; then
  echo "dev overlay uses $tag but app-ref.txt says sha-${ref:0:12}"
  exit 1
fi
echo "dev overlay tag $tag matches app-ref.txt"
