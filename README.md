# paywall-lab-platform

[![lint](https://github.com/erencivril/paywall-lab-platform/actions/workflows/lint.yml/badge.svg)](https://github.com/erencivril/paywall-lab-platform/actions/workflows/lint.yml)
[![build](https://github.com/erencivril/paywall-lab-platform/actions/workflows/build.yml/badge.svg)](https://github.com/erencivril/paywall-lab-platform/actions/workflows/build.yml)
[![e2e](https://github.com/erencivril/paywall-lab-platform/actions/workflows/e2e.yml/badge.svg)](https://github.com/erencivril/paywall-lab-platform/actions/workflows/e2e.yml)
[![quickstart](https://github.com/erencivril/paywall-lab-platform/actions/workflows/quickstart.yml/badge.svg)](https://github.com/erencivril/paywall-lab-platform/actions/workflows/quickstart.yml)

GitOps delivery for [paywall-lab](https://github.com/erencivril/paywall-lab): Terraform, Kubernetes (kind), Argo CD and GitHub Actions.

paywall-lab is a Go subscription and paywall backend with PostgreSQL. This repository does not contain the application code. It contains everything that gets the application from a git commit to a running, checked deployment:

- a GitHub Actions workflow that builds, scans and publishes the container image,
- Kustomize manifests for a `dev` and a `prod` environment,
- Terraform that installs Argo CD on a kind cluster and tells it to watch this repository,
- an end-to-end workflow that runs all of that in a fresh cluster on every push, then breaks the release on purpose and rolls it back,
- a Terraform module for the AWS side (image registry, state bucket, GitHub OIDC role) that is tested with a mocked provider.

Everything runs in GitHub Actions runners or on a laptop with Docker. Nothing needs a cloud account.

## Architecture

```mermaid
flowchart LR
    dev([developer]) -->|pull request| repo[(this repo<br/>deploy/overlays/dev)]
    app[(paywall-lab repo)] -->|checkout at app-ref.txt| build
    subgraph GitHub Actions
      build[build.yml<br/>buildx, Trivy, push] --> promote[promote.yml<br/>kustomize edit set image]
      lint[lint.yml<br/>fmt, validate, tflint,<br/>terraform test, kubeconform, Trivy]
      e2e[e2e.yml<br/>kind + Terraform + Argo CD<br/>smoke, pytest, failure drill]
    end
    build -->|push| ghcr[(ghcr.io/erencivril/paywall-lab)]
    promote -->|opens PR with new tag| repo
    subgraph kind cluster
      tf[Terraform<br/>infra/cluster] -->|installs| argo[Argo CD]
      argo -->|polls git, syncs| ns[namespace paywall-dev<br/>paywall-lab + PostgreSQL]
    end
    repo -.->|watched by| argo
    ghcr -.->|image pulled by| ns
```

## How the GitOps loop works

1. `build.yml` checks out paywall-lab at the commit in `app-ref.txt`, builds the image, scans it with Trivy and pushes `ghcr.io/erencivril/paywall-lab:sha-<first 12 characters of the commit>`. A tag that already exists is not pushed again.
2. After a push, the `promote` job (`promote.yml`) runs `kustomize edit set image` on `deploy/overlays/dev` and opens a pull request. It also starts `lint` and `e2e` on that branch, because workflow runs created by `GITHUB_TOKEN` events do not start other workflows.
3. Merging the pull request changes git. That is the only way a new version reaches the cluster.
4. Argo CD polls this repository, renders `deploy/overlays/dev` with Kustomize and applies the result. `selfHeal` puts back anything changed by hand and `prune` removes objects that are no longer in git.
5. Rollback is `git revert`. The failure drill below does exactly that.

Argo CD never talks to the registry or to CI. It only reads git. CI never has credentials for the cluster.

## Repository layout

| Path | What it is |
|---|---|
| `deploy/base` | Deployment, Service, PostgreSQL StatefulSet, generated ConfigMap |
| `deploy/overlays/dev` | image tag, debug endpoints on (the API tests need them) |
| `deploy/overlays/prod` | 3 replicas, bigger limits, PodDisruptionBudget, HorizontalPodAutoscaler |
| `infra/cluster` | Terraform: Argo CD, metrics-server, namespace, generated secret, Argo CD Application |
| `infra/aws` | Terraform: ECR, KMS, S3 state bucket, GitHub OIDC provider and role, plus `tests/` |
| `scripts/` | `smoke.sh`, `failure-drill.sh`, `collect-diagnostics.sh`, `check-versions.sh`, `terraform-test-mutations.sh` |
| `docs/decisions` | five short decision records |
| `docs/runbook.md` | commands for looking at a running cluster |
| `app-ref.txt` | the paywall-lab commit that the dev image and the tests come from |

## Quickstart

Needs Docker, [kind](https://kind.sigs.k8s.io/), kubectl and Terraform 1.10 or later.

```sh
make up       # kind cluster, then Terraform installs Argo CD and the app, waits for Synced and Healthy
make smoke    # port-forward and run scripts/smoke.sh against the service
make down     # delete the cluster and the local Terraform state
```

`make up` deploys the revision `main` from GitHub, not your working copy. To try a branch: `make up REV=my-branch` (push it first). The `quickstart` workflow runs these same three commands on a runner.

`make lint` and `make test` need terraform, tflint, kustomize, kubeconform, yamllint and shellcheck on the path. `make test` runs the AWS module tests and the mutation check.

## What the workflows check

| Workflow | What it does |
|---|---|
| `lint` | actionlint, yamllint, shellcheck, Trivy config scan, `terraform fmt`/`validate`/tflint for both modules, `terraform test` and the mutation check for `infra/aws`, kustomize build and kubeconform for both overlays, Trivy scan of the rendered manifests |
| `build` | image build, Trivy report and gate (fails on a fixable CRITICAL), push to GHCR, then the promotion pull request |
| `e2e` | kind, `terraform apply`, `terraform plan` shows no drift, Argo CD Synced and Healthy at the commit under test, smoke test, paywall-lab's own pytest suite, `kubectl top`, failure drill |
| `quickstart` | `make up`, `make smoke`, `make down` as written in this README |
| `promote` | opens the pull request that changes the image tag |

Numbers are printed in each run's summary page. In the runs I checked, one e2e run took about 4.5 minutes and reported:

- Argo CD Synced and Healthy on the exact commit under test, 16 seconds after `terraform apply` finished in one run,
- smoke test 8/8,
- paywall-lab pytest 198 passed (`tests/api` and `tests/contract`) against the service in the cluster,
- failure drill 15/15 checks, 139 seconds,
- `terraform test` for `infra/aws`: 13 passed, and the mutation check kills 6 of 6 deliberate breakages.

## Failure drill

`scripts/failure-drill.sh` runs at the end of `e2e`, on a temporary branch `drill/<run id>` that is deleted afterwards:

1. Argo CD is pointed at the branch and must be Synced and Healthy.
2. A commit sets the image tag to one that does not exist.
3. Argo CD syncs it. The new pod must stop in `ImagePullBackOff` or `ErrImagePull`. The old pod must still be Ready and be the only endpoint of the Service, `kubectl rollout status` must report an unfinished rollout, and the smoke test must still pass. This works because the Deployment uses `maxUnavailable: 0`.
4. Argo CD stays Synced (git says what the cluster has) but its health must leave Healthy and become Degraded once `progressDeadlineSeconds` (120 s) passes.
5. The script runs `git revert` on the bad commit and pushes it. Argo CD must become Synced and Healthy at the revert commit, the Deployment must use the good tag, the original pod must be the one serving again, and the smoke test must pass.

Events, `describe` output, the Argo CD Application YAML and a timeline are saved in the `e2e-evidence` artifact for three points in time (before, bad release, recovered). If any step of `e2e` fails, `collect-diagnostics.sh` adds pod logs and Argo CD controller logs.

## The AWS module

`infra/aws` describes what the delivery pipeline would use in a real account: an ECR repository (immutable tags, scan on push, KMS, lifecycle policy), an S3 bucket for Terraform state (versioning, KMS, all public access blocked, TLS only, native lock file with `use_lockfile`, no DynamoDB), and a GitHub Actions OIDC provider with an IAM role that only `repo:erencivril/paywall-lab-platform:ref:refs/heads/main` can assume.

**It has never been applied to a real AWS account.** It is checked with `terraform validate`, tflint with the AWS ruleset, a Trivy config scan and `terraform test` with `mock_provider "aws"`. Those tests prove the configuration asks for the right settings. They cannot prove that AWS accepts it. See [decision 5](docs/decisions/0005-mocked-provider-for-aws-tests.md).

The images in this project are pushed to GHCR, not ECR, because there is no AWS account to push to.

## Decisions

1. [kind instead of k3s](docs/decisions/0001-kind-instead-of-k3s.md)
2. [Argo CD instead of Flux](docs/decisions/0002-argo-cd-instead-of-flux.md)
3. [Kustomize instead of Helm for the app](docs/decisions/0003-kustomize-for-the-app.md)
4. [Local state for the cluster module, S3 for the AWS module](docs/decisions/0004-local-state-for-the-cluster-module.md)
5. [Mocked provider for the AWS tests](docs/decisions/0005-mocked-provider-for-aws-tests.md)

## Limitations

- No real AWS. The AWS module is mock-tested only (see above).
- One node. kind cannot show node failure, drain, topology spreading or a PodDisruptionBudget doing its job. The prod overlay is rendered and schema-checked, but only the dev overlay is ever deployed.
- No ingress, TLS or DNS. The service is reached with `kubectl port-forward`.
- PostgreSQL is a single-replica StatefulSet with no backup. It is a lab database, not a production one.
- Generated passwords are stored in the Terraform state file in plain text. That is acceptable for a throwaway cluster only (decision 4).
- The Argo CD UI is not exposed. To look at it: `kubectl -n argocd port-forward svc/argocd-server 8443:443`.
- The paywall-lab pytest suite runs from outside the cluster through a port-forward, so network paths inside the cluster are covered only by the probes and the smoke test.
- The application has no `/metrics` endpoint, so monitoring here is metrics-server plus the [runbook](docs/runbook.md), not Prometheus.
- The Trivy image gate only fails on fixable CRITICAL findings. The full report is uploaded as an artifact. Accepted findings must be listed in `.trivyignore.yaml` with a reason and an expiry date; it is empty today.
- Promotion opens a pull request that a person merges. There is no automatic merge and no staging gate. Prod can be updated by running the same workflow with `environment: prod`, but prod is never deployed.

## What went wrong along the way

These come from real workflow runs while building this repository.

- **Trivy flagged a Kustomize patch.** The first lint run scanned `deploy/` directly. `deploy/overlays/prod/app-deployment-patch.yaml` is only a fragment of a Deployment, so it looked like a Deployment without a security context. Fix: scan the output of `kustomize build` instead, which is what Argo CD applies.
- **The failure drill selected pods with a JSONPath filter that kubectl rejects.** The nested filter `?(@.status.conditions[?(@.type=="Ready")]...)` failed with an "unterminated filter" error, so the "old pod is still Ready" checks ran with an empty pod name and 2 of 14 checks failed. Fix: use `kubectl get -o json | jq`. The failed run still produced the diagnostics artifact, which is how the cause was found.
- **A cancelled run leaves a branch behind.** The drill creates `drill/<run id>` and deletes it with a shell `trap`. When newer pushes cancelled two runs, the trap never ran and two branches were left over. Fix: e2e runs are queued instead of cancelled. A run that is killed by the runner timeout or by hand can still leave its branch behind; delete `drill/*` branches manually if you see them.
- **A short commit SHA is not accepted by `actions/checkout`.** `build.yml` failed when started by hand with a 12 character SHA. Fix: resolve the input to a full SHA with the GitHub API before checkout.
- **Pull requests opened by the promote workflow do not start CI.** Their `pull_request` runs stay at "action required" because the pull request was created with `GITHUB_TOKEN`. Fix: `promote.yml` starts lint and e2e itself with `gh workflow run` on the branch.
- **A mistyped commit SHA passed the first promote check.** The image tag only holds 12 characters, so a wrong tail still matched an existing image, and the e2e job then failed at checkout with `not our ref`. Fix: `promote.yml` now asks the GitHub API whether the full commit exists before it changes anything.

## License

MIT, see [LICENSE](LICENSE).
