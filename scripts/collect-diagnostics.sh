#!/usr/bin/env bash
# Collect what is needed to debug a failed deploy: events, pod state, logs,
# and Argo CD application status when Argo CD is installed.
# Usage: scripts/collect-diagnostics.sh <namespace> <output-dir>
set -u

NS="${1:?namespace}"
OUT="${2:?output dir}"
mkdir -p "$OUT"

run() { # file, command...
  local file="$1"
  shift
  { echo "\$ $*"; "$@" 2>&1; } >"$OUT/$file" || true
}

run nodes.txt kubectl get nodes -o wide
run all.txt kubectl -n "$NS" get all,pvc,configmap -o wide
run events.txt kubectl -n "$NS" get events --sort-by=.lastTimestamp
run describe-pods.txt kubectl -n "$NS" describe pods
run describe-deployments.txt kubectl -n "$NS" describe deployments,replicasets,statefulsets
run rollout-history.txt kubectl -n "$NS" rollout history deployment/paywall-lab

for pod in $(kubectl -n "$NS" get pods -o name 2>/dev/null); do
  name="${pod#pod/}"
  run "logs-$name.txt" kubectl -n "$NS" logs "$pod" --all-containers --tail=300
  run "logs-$name-previous.txt" kubectl -n "$NS" logs "$pod" --all-containers --previous --tail=300
done

if kubectl get ns argocd >/dev/null 2>&1; then
  run argocd-applications.yaml kubectl -n argocd get applications.argoproj.io -o yaml
  run argocd-pods.txt kubectl -n argocd get pods
  run argocd-events.txt kubectl -n argocd get events --sort-by=.lastTimestamp
  run argocd-repo-server.log kubectl -n argocd logs deploy/argocd-repo-server --tail=200
  run argocd-application-controller.log kubectl -n argocd logs statefulset/argocd-application-controller --tail=200
fi

echo "diagnostics written to $OUT"
