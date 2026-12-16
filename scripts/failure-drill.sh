#!/usr/bin/env bash
# Failure drill: ship a release that cannot start, prove that the old version
# keeps serving and that Argo CD reports the problem, then roll back with a git
# revert and prove recovery.
#
# It works on a throwaway branch (drill/<run id>) of the repository that CI
# checked out. The Argo CD Application is pointed at that branch for the
# duration of the drill and the branch is deleted at the end.
#
# Needs: kubectl, git with write access to origin, curl, jq, and a running
# Argo CD Application. Writes evidence to $EVIDENCE_DIR (default artifacts/drill).
set -uo pipefail

APP="${APP:-paywall-dev}"
NAMESPACE="${NAMESPACE:-paywall-dev}"
LOCAL_PORT="${LOCAL_PORT:-8080}"
OVERLAY_FILE="${OVERLAY_FILE:-deploy/overlays/dev/kustomization.yaml}"
EVIDENCE_DIR="${EVIDENCE_DIR:-artifacts/drill}"
BRANCH="drill/${GITHUB_RUN_ID:-local-$$}"
BAD_TAG="sha-0000000drill"
BASE_URL="http://127.0.0.1:$LOCAL_PORT"
SELECTOR="app.kubernetes.io/name=paywall-lab,app.kubernetes.io/component=api"

mkdir -p "$EVIDENCE_DIR"
TIMELINE="$EVIDENCE_DIR/timeline.txt"
: >"$TIMELINE"
pass=0
fail=0
start_ts=$(date +%s)

log() { echo "[$(($(date +%s) - start_ts))s] $*" | tee -a "$TIMELINE"; }

assert() { # description, status (0 = check passed)
  if [ "$2" -eq 0 ]; then
    pass=$((pass + 1))
    log "PASS $1"
  else
    fail=$((fail + 1))
    log "FAIL $1"
  fi
}

app_field() { kubectl -n argocd get "application/$APP" -o jsonpath="$1"; }

refresh() { kubectl -n argocd annotate "application/$APP" argocd.argoproj.io/refresh=hard --overwrite >/dev/null; }

wait_for() { # timeout seconds, description, command...
  local timeout="$1" what="$2"
  shift 2
  local end=$(($(date +%s) + timeout))
  while [ "$(date +%s)" -lt "$end" ]; do
    if "$@" >/dev/null 2>&1; then
      return 0
    fi
    sleep 3
  done
  log "timed out after ${timeout}s waiting for: $what"
  return 1
}

restart_port_forward() {
  pkill -f "kubectl.*port-forward" 2>/dev/null || true
  sleep 1
  kubectl -n "$NAMESPACE" port-forward svc/paywall-lab "$LOCAL_PORT:80" >"$EVIDENCE_DIR/port-forward.log" 2>&1 &
  wait_for 30 "port-forward answers" curl -fs "$BASE_URL/healthz"
}

ready_pods() { # names of pods whose Ready condition is true
  kubectl -n "$NAMESPACE" get pods -l "$SELECTOR" -o json |
    jq -r '.items[] | select(any(.status.conditions[]?; .type == "Ready" and .status == "True")) | .metadata.name'
}

endpoint_pods() { # pods that the Service currently sends traffic to
  kubectl -n "$NAMESPACE" get endpointslices -l kubernetes.io/service-name=paywall-lab -o json |
    jq -r '.items[].endpoints[]? | select(.conditions.ready == true) | .targetRef.name'
}

image_stuck() { # true when a pod cannot pull its image
  kubectl -n "$NAMESPACE" get pods -l "$SELECTOR" \
    -o jsonpath='{range .items[*]}{.status.containerStatuses[*].state.waiting.reason}{"\n"}{end}' |
    grep -qE 'ImagePullBackOff|ErrImagePull'
}

sync_and_health() { app_field '{.status.sync.status}/{.status.health.status}'; }

collect() { # label
  local dir="$EVIDENCE_DIR/$1"
  mkdir -p "$dir"
  kubectl -n "$NAMESPACE" get pods,replicasets,deployments,endpointslices -o wide >"$dir/workloads.txt" 2>&1
  kubectl -n "$NAMESPACE" get events --sort-by=.lastTimestamp >"$dir/events.txt" 2>&1
  kubectl -n "$NAMESPACE" describe pods -l "$SELECTOR" >"$dir/describe-pods.txt" 2>&1
  kubectl -n "$NAMESPACE" rollout history deployment/paywall-lab >"$dir/rollout-history.txt" 2>&1
  kubectl -n argocd get "application/$APP" -o yaml >"$dir/argocd-application.yaml" 2>&1
}

cleanup() {
  log "cleanup: pointing the Application back at $ORIGINAL_REVISION and deleting $BRANCH"
  kubectl -n argocd patch "application/$APP" --type merge \
    -p "{\"spec\":{\"source\":{\"targetRevision\":\"$ORIGINAL_REVISION\"}}}" >/dev/null 2>&1 || true
  git push origin --delete "$BRANCH" >/dev/null 2>&1 || true
}

# --- setup ------------------------------------------------------------------

ORIGINAL_REVISION="$(app_field '{.spec.source.targetRevision}')"
GOOD_TAG="$(sed -n 's/^ *newTag: *//p' "$OVERLAY_FILE")"
log "start: Application $APP at $ORIGINAL_REVISION, image tag $GOOD_TAG"

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git checkout -q -b "$BRANCH"
if ! git push -q origin "$BRANCH"; then
  log "cannot create $BRANCH on origin"
  exit 1
fi
trap cleanup EXIT

kubectl -n argocd patch "application/$APP" --type merge \
  -p "{\"spec\":{\"source\":{\"targetRevision\":\"$BRANCH\"}}}" >/dev/null
refresh
wait_for 120 "Application Synced and Healthy on the drill branch" \
  bash -c "[ \"\$(kubectl -n argocd get application/$APP -o jsonpath='{.status.sync.status}/{.status.health.status}')\" = Synced/Healthy ]"
rc=$?
assert "Application is Synced and Healthy on $BRANCH before the drill" "$rc"

OLD_POD="$(ready_pods | head -n1)"
log "serving pod before the bad release: $OLD_POD"
restart_port_forward
collect 0-before

# --- 1. bad release ---------------------------------------------------------

sed -i "s|newTag: .*|newTag: $BAD_TAG|" "$OVERLAY_FILE"
git commit -q -am "drill: deploy an image tag that does not exist"
git push -q origin "$BRANCH"
BAD_COMMIT="$(git rev-parse HEAD)"
log "pushed bad release $BAD_COMMIT (tag $BAD_TAG)"
refresh

wait_for 120 "Argo CD to sync the bad commit" \
  bash -c "[ \"\$(kubectl -n argocd get application/$APP -o jsonpath='{.status.sync.revision}')\" = $BAD_COMMIT ]"
rc=$?
assert "Argo CD picked up the bad commit" "$rc"

wait_for 120 "a new pod stuck on the image pull" image_stuck
rc=$?
assert "the new pod is stuck in ImagePullBackOff or ErrImagePull" "$rc"

# --- 2. the old version must still serve ------------------------------------

ready_pods | grep -qx "$OLD_POD"
rc=$?
assert "the old pod ($OLD_POD) is still Ready" "$rc"

[ "$(endpoint_pods | sort -u)" = "$OLD_POD" ]
rc=$?
assert "the Service sends traffic only to the old pod" "$rc"

kubectl -n "$NAMESPACE" rollout status deployment/paywall-lab --timeout=5s >"$EVIDENCE_DIR/rollout-status-bad.txt" 2>&1
rc=$?
assert "kubectl rollout status reports the rollout as not finished" "$([ "$rc" -ne 0 ] && echo 0 || echo 1)"

restart_port_forward
scripts/smoke.sh "$BASE_URL" >"$EVIDENCE_DIR/smoke-during-bad-release.txt" 2>&1
rc=$?
assert "smoke test passes while the bad release is stuck ($(tail -n1 "$EVIDENCE_DIR/smoke-during-bad-release.txt"))" "$rc"

# --- 3. Argo CD must show the problem ---------------------------------------

[ "$(app_field '{.status.sync.status}')" = Synced ]
rc=$?
assert "Argo CD sync status is Synced (git asks for the bad tag and the cluster matches it)" "$rc"

health="$(app_field '{.status.health.status}')"
assert "Argo CD health is not Healthy right after the bad release (it is $health)" "$([ "$health" != Healthy ] && echo 0 || echo 1)"

wait_for 180 "Argo CD health to become Degraded" \
  bash -c "[ \"\$(kubectl -n argocd get application/$APP -o jsonpath='{.status.health.status}')\" = Degraded ]"
rc=$?
assert "Argo CD health becomes Degraded after the progress deadline" "$rc"
collect 1-bad-release

# --- 4. roll back with git ---------------------------------------------------

git revert --no-edit HEAD >/dev/null
git push -q origin "$BRANCH"
REVERT_COMMIT="$(git rev-parse HEAD)"
log "pushed revert $REVERT_COMMIT"
refresh

wait_for 180 "Argo CD to be Synced and Healthy at the revert commit" \
  bash -c "[ \"\$(kubectl -n argocd get application/$APP -o jsonpath='{.status.sync.status}/{.status.health.status}/{.status.sync.revision}')\" = Synced/Healthy/$REVERT_COMMIT ]"
rc=$?
assert "Argo CD is Synced and Healthy again at the revert commit" "$rc"

image="$(kubectl -n "$NAMESPACE" get deployment/paywall-lab -o jsonpath='{.spec.template.spec.containers[0].image}')"
assert "the Deployment uses the good tag again ($image)" "$([[ "$image" == *":$GOOD_TAG" ]] && echo 0 || echo 1)"

kubectl -n "$NAMESPACE" rollout status deployment/paywall-lab --timeout=60s >"$EVIDENCE_DIR/rollout-status-recovered.txt" 2>&1
rc=$?
assert "kubectl rollout status reports a finished rollout" "$rc"

[ "$(ready_pods)" = "$OLD_POD" ] && [ "$(endpoint_pods | sort -u)" = "$OLD_POD" ]
rc=$?
assert "the original pod ($OLD_POD) is the one serving again: the rollback reused its ReplicaSet" "$rc"

restart_port_forward
scripts/smoke.sh "$BASE_URL" >"$EVIDENCE_DIR/smoke-after-recovery.txt" 2>&1
rc=$?
assert "smoke test passes after recovery ($(tail -n1 "$EVIDENCE_DIR/smoke-after-recovery.txt"))" "$rc"
collect 2-recovered

# --- result -----------------------------------------------------------------

log "failure drill: $pass passed, $fail failed, $(($(date +%s) - start_ts))s"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Failure drill"
    echo ""
    echo "$pass checks passed, $fail failed."
    echo ""
    echo '```'
    cat "$TIMELINE"
    echo '```'
  } >>"$GITHUB_STEP_SUMMARY"
fi
[ "$fail" -eq 0 ]
