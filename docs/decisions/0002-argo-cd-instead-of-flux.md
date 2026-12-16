# 2. Argo CD instead of Flux

Status: accepted

## Context

Something inside the cluster has to watch git and apply what it finds. Both Argo CD and Flux do this.

## Decision

Use Argo CD, installed from the official `argo-cd` Helm chart at a pinned version.

## Why

- An Application has a clear status: sync status (does the cluster match git) and health (do the workloads work). The e2e workflow and the failure drill wait on exactly those two fields.
- The UI helps when learning what Argo CD is doing, even though CI only uses `kubectl`.
- The Application is a single resource that Terraform can create.

## Why not Flux

Flux is also a good choice and is more "just Kubernetes controllers". Flux Kustomization and HelmRelease objects would work here too. Argo CD was picked for the visible sync and health model and because it is the tool the author wanted to learn first.

## Consequences

- A single Application, not an app-of-apps. With one app and one environment per cluster, a root Application would add a level without adding anything. It becomes useful when there are several apps or environments in one cluster.
- Argo CD only polls git every `timeout.reconciliation` (30s here, 120s by default). The drill forces a refresh with an annotation instead of waiting.
