# 3. Kustomize instead of Helm for the app

Status: accepted

## Context

paywall-lab is one Deployment, one Service, one StatefulSet for PostgreSQL and a ConfigMap. It has two environments that differ in replicas, resources, one config value and two extra objects in prod.

## Decision

Plain manifests in `deploy/base`, with overlays in `deploy/overlays/dev` and `deploy/overlays/prod`. Helm is still used, but only to install third-party software (Argo CD, metrics-server).

## Why

- The base files are valid Kubernetes YAML that can be read without a template language.
- Overlays express the differences as patches and an `images:` list, and `kustomize edit set image` gives the promotion workflow a one-line change that does not touch anything else.
- `kustomize build` output is what Argo CD applies, so CI can render it, run kubeconform and scan it with Trivy.

## Why not a Helm chart

A chart would add values files and templating for two small differences. It would be the better choice if other people had to install the app with their own settings.

## Consequences

- The `images:` entry in each overlay is the only place the image tag lives. A check (`scripts/check-versions.sh`) keeps the dev tag equal to `app-ref.txt`.
- The ConfigMap is generated, so its name has a hash suffix and a config change rolls the pods.
- Secrets are not in git. Terraform creates `paywall-secrets`.
