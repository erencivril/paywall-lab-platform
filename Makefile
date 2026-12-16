CLUSTER    ?= paywall
KIND_NODE  ?= kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
# Argo CD deploys this git revision of the repository. It reads from GitHub,
# so local, unpushed changes are not deployed. That is the point of GitOps.
REV        ?= main
LOCAL_PORT ?= 18080
TF_CLUSTER := terraform -chdir=infra/cluster

.DEFAULT_GOAL := help
.PHONY: help up smoke down lint test

help: ## list the targets
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | sed 's/:.*## /\t/'

up: ## kind cluster, then Argo CD and the app through Terraform (needs docker, kind, kubectl, terraform)
	@kind get clusters | grep -qx '$(CLUSTER)' || kind create cluster --name '$(CLUSTER)' --image '$(KIND_NODE)' --wait 120s
	$(TF_CLUSTER) init -input=false -lockfile=readonly
	$(TF_CLUSTER) apply -auto-approve -input=false -var 'kube_context=kind-$(CLUSTER)' -var 'target_revision=$(REV)'
	kubectl --context 'kind-$(CLUSTER)' -n argocd wait application/paywall-dev --for=jsonpath='{.status.sync.status}'=Synced --timeout=300s
	kubectl --context 'kind-$(CLUSTER)' -n argocd wait application/paywall-dev --for=jsonpath='{.status.health.status}'=Healthy --timeout=300s
	@echo "Up. Try: make smoke"

smoke: ## port-forward the service and run scripts/smoke.sh against it
	@set -e; \
	secret="$$(kubectl --context 'kind-$(CLUSTER)' -n paywall-dev get secret paywall-secrets -o jsonpath='{.data.NOTIFICATION_SIGNING_SECRET}' | base64 --decode)"; \
	kubectl --context 'kind-$(CLUSTER)' -n paywall-dev port-forward svc/paywall-lab '$(LOCAL_PORT):80' >/dev/null 2>&1 & \
	pf=$$!; trap 'kill $$pf' EXIT; \
	for i in $$(seq 1 30); do curl -fs 'http://127.0.0.1:$(LOCAL_PORT)/healthz' >/dev/null && break; sleep 1; done; \
	NOTIFICATION_SIGNING_SECRET="$$secret" scripts/smoke.sh 'http://127.0.0.1:$(LOCAL_PORT)'

down: ## delete the kind cluster and the local Terraform state
	-kind delete cluster --name '$(CLUSTER)'
	rm -f infra/cluster/terraform.tfstate infra/cluster/terraform.tfstate.backup

lint: ## formatting, validation, tflint, kustomize + kubeconform, yamllint, shellcheck
	terraform fmt -check -recursive -diff infra
	@for dir in infra/cluster infra/aws; do \
		echo "== $$dir"; \
		terraform -chdir=$$dir init -backend=false -input=false -lockfile=readonly >/dev/null && \
		terraform -chdir=$$dir validate && \
		(cd $$dir && tflint --init >/dev/null && tflint --format compact) || exit 1; \
	done
	@mkdir -p rendered
	@for overlay in dev prod; do \
		kustomize build deploy/overlays/$$overlay > rendered/$$overlay.yaml && \
		kubeconform -strict -summary -kubernetes-version 1.36.4 rendered/$$overlay.yaml || exit 1; \
	done
	scripts/check-versions.sh
	yamllint --strict .
	shellcheck scripts/*.sh

test: ## terraform tests for the AWS module (mocked provider) and the mutation check
	terraform -chdir=infra/aws init -backend=false -input=false -lockfile=readonly >/dev/null
	terraform -chdir=infra/aws test
	scripts/terraform-test-mutations.sh
