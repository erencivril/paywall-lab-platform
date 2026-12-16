# 1. kind instead of k3s for the cluster

Status: accepted

## Context

The cluster has to run inside a GitHub Actions runner, start in under a minute and be thrown away after every run. The same setup should work on a laptop with Docker and nothing else.

## Decision

Use kind (Kubernetes in Docker) with a pinned node image, `kindest/node:v1.36.4`. `helm/kind-action` creates it in CI and `make up` creates it locally.

## Why not k3s

k3s is a good fit for a small real server. Here it would have to be installed on the runner with a script, and it ships Traefik, a service load balancer and a different default storage setup. kind runs upstream Kubernetes in a container, the node image tag is the Kubernetes version, and it has a maintained GitHub Action. For tests that must behave like upstream, that is simpler.

## Consequences

- A kind cluster is one node. Anti-affinity, node drain and PodDisruptionBudget behaviour cannot be shown properly.
- No cloud load balancer or ingress controller. Services are reached with `kubectl port-forward`.
- The Kubernetes version in `kubeconform` (1.36.4) is kept equal to the node image.
