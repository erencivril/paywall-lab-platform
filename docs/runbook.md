# Runbook

Commands for looking at the cluster that `make up` creates. Namespace is `paywall-dev`. Add `--context kind-paywall` if kubectl points somewhere else.

## Is it healthy?

```sh
kubectl -n argocd get application paywall-dev          # SYNC STATUS and HEALTH STATUS
kubectl -n paywall-dev get pods,svc,pvc
kubectl -n paywall-dev rollout status deployment/paywall-lab
make smoke
```

`Synced` means the cluster matches git. `Healthy` means the workloads work. `Synced` and `Degraded` is what a bad release looks like (see the failure drill in the README).

## Resource use

metrics-server is installed by Terraform, so these work after about a minute:

```sh
kubectl top nodes
kubectl -n paywall-dev top pods
```

The app has no `/metrics` endpoint, so there is nothing for Prometheus to scrape. kube-prometheus-stack was left out on purpose: it is too heavy for a CI runner and would have nothing app-specific to show.

## A pod does not become Ready

```sh
kubectl -n paywall-dev get events --sort-by=.lastTimestamp
kubectl -n paywall-dev describe pod <pod>      # Events at the bottom, Last State, Reason
kubectl -n paywall-dev logs <pod>              # --previous for the last crashed container
```

| Status | Usual cause | Check |
|---|---|---|
| `ImagePullBackOff`, `ErrImagePull` | Tag does not exist, registry unreachable, private image without a pull secret | `describe pod` events; `docker buildx imagetools inspect ghcr.io/erencivril/paywall-lab:<tag>` |
| `CrashLoopBackOff` | The process exits. paywall-lab exits on a missing `DATABASE_URL` or `NOTIFICATION_SIGNING_SECRET`, or if the database is unreachable for 30 s | `logs --previous`, then `get secret paywall-secrets` for the keys |
| `Running` but `0/1` Ready | Readiness probe fails. `/healthz` also checks the database | `describe pod` for probe failures; `kubectl exec` is not available (distroless), use `port-forward` and `curl` |
| `Pending` | No node has the requested CPU or memory, or the PVC is unbound | `describe pod` (FailedScheduling), `get pvc` |
| `OOMKilled` | Memory limit reached | `describe pod` Last State; raise the limit in the overlay |

## The application is OutOfSync or Degraded

```sh
kubectl -n argocd get application paywall-dev -o yaml     # status.conditions, status.resources
kubectl -n argocd logs deploy/argocd-repo-server --tail=100   # manifest render errors
kubectl -n argocd logs statefulset/argocd-application-controller --tail=100
```

To see what Argo CD would render: `kustomize build deploy/overlays/dev`.

## Roll back

Change git, not the cluster. `selfHeal` reverts manual edits to managed objects.

```sh
git revert <bad-commit>        # then merge it; Argo CD applies the old tag
kubectl -n paywall-dev rollout history deployment/paywall-lab
```

`kubectl rollout undo` also works in an emergency, but Argo CD will put the git version back on the next sync.

## What CI saves when e2e fails

The `e2e-evidence` artifact has events, `describe` output, pod logs (current and previous), the Argo CD Application YAML and the Argo CD controller and repo-server logs. The failure drill adds the same set for three points in time: before, during the bad release and after recovery.
