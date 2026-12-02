# DevSecOps GitOps platform - one entry point for every step.  `make help`
SHELL := /bin/bash
.DEFAULT_GOAL := help
TF      := terraform -chdir=terraform
TFVARS  ?= localstack.tfvars
IMAGE   ?= localhost:5001/inventory-api
TAG     ?= 1.1.0
NS      ?= inventory-dev

help: ## Show this help
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-16s\033[0m %s\n",$$1,$$2}'

tools-check: ## Check required CLIs
	@for t in docker terraform kubectl helm trivy aws kind yq git python3; do \
	  command -v $$t >/dev/null && printf "  OK   %s\n" $$t || printf "  MISS %s\n" $$t; done

env-up: ## Start LocalStack + registry + kind cluster
	scripts/setup-local-env.sh

env-down: ## Delete kind cluster, registry and LocalStack
	-kind delete cluster --name devsecops
	-docker rm -f kind-registry localstack

## ---------- application ----------
lint: ## Ruff lint + format check
	cd app && .venv/bin/ruff check src tests && .venv/bin/ruff format --check src tests

test: ## Unit tests
	cd app && (test -d .venv || python3 -m venv .venv) && .venv/bin/pip install -q -r requirements-dev.txt && .venv/bin/pytest -v -o addopts=""

build: ## Build the image (TAG=...)
	docker build --build-arg IMAGE_TAG=$(TAG) -t $(IMAGE):$(TAG) app/

run: ## Run the container hardened + smoke test
	-docker rm -f inventory-api-test
	docker run -d --name inventory-api-test -p 8080:8080 --read-only --cap-drop=ALL --security-opt no-new-privileges $(IMAGE):$(TAG)
	until [ "$$(docker inspect -f '{{.State.Health.Status}}' inventory-api-test)" = healthy ]; do sleep 2; done
	app/scripts/smoke_test.sh http://localhost:8080; docker rm -f inventory-api-test

push: ## Push the image to the registry
	docker push $(IMAGE):$(TAG)

## ---------- security ----------
scan-fs: ## Trivy fs (deps + secrets + misconfig)
	trivy fs --config trivy.yaml --ignorefile .trivyignore --scanners vuln,secret,misconfig --severity HIGH,CRITICAL --exit-code 1 --skip-dirs app/.venv,terraform/.terraform,scripts/sandbox,evidence,.ci-reports .

scan-iac: ## Trivy config (Terraform both profiles, Helm, K8s, ArgoCD)
	trivy config --exit-code 1 --tf-vars terraform/localstack.tfvars terraform/
	trivy config --exit-code 1 --tf-vars terraform/aws.tfvars.example terraform/
	trivy config --ignorefile .trivyignore --exit-code 1 --helm-values helm/inventory-api/values-prod.yaml --helm-set image.repository=123456789012.dkr.ecr.eu-west-3.amazonaws.com/devsecops-gitops/inventory-api helm/inventory-api
	trivy config --ignorefile .trivyignore --exit-code 1 k8s/
	trivy config --ignorefile .trivyignore --exit-code 1 argocd/

scan-image: ## Trivy image report + CRITICAL gate
	trivy image --config trivy.yaml --scanners vuln $(IMAGE):$(TAG)
	trivy image --scanners vuln --severity CRITICAL --ignore-unfixed --exit-code 1 $(IMAGE):$(TAG)

sbom: ## CycloneDX SBOM of the image
	trivy image --format cyclonedx --output sbom.cdx.json $(IMAGE):$(TAG)

## ---------- terraform (LocalStack by default, TFVARS=aws.tfvars for AWS) ----------
tf-init: ## terraform init
	$(TF) init
tf-validate: ## fmt check + validate
	$(TF) fmt -check -recursive && $(TF) validate
tf-plan: ## terraform plan
	$(TF) plan -var-file=$(TFVARS) -out=tfplan
tf-apply: ## terraform apply (saved plan)
	$(TF) apply tfplan
tf-destroy: ## terraform destroy
	$(TF) destroy -var-file=$(TFVARS)
iam-test: ## IAM least-privilege test matrix
	scripts/iam-least-privilege-test.sh

## ---------- kubernetes ----------
k8s-platform: ## Namespaces (PSA restricted), quotas, RBAC
	kubectl apply -f k8s/platform/
helm-deploy: ## Direct Helm deploy (without ArgoCD)
	helm upgrade --install inventory-api helm/inventory-api -n $(NS) -f helm/inventory-api/values-dev.yaml --wait
	helm test inventory-api -n $(NS) --logs
rbac-test: ## kubectl auth can-i matrix
	scripts/rbac-test.sh

## ---------- gitops ----------
argocd-install: ## Install ArgoCD
	scripts/install-argocd.sh
gitops-bootstrap: ## Register AppProjects + Applications in ArgoCD
	scripts/gitops-bootstrap.sh
ci-local: ## Run the whole CI/CD pipeline locally
	scripts/ci-local.sh

all: test scan-fs scan-iac build scan-image ## Quality + security gates
.PHONY: help tools-check env-up env-down lint test build run push scan-fs scan-iac scan-image sbom tf-init tf-validate tf-plan tf-apply tf-destroy iam-test k8s-platform helm-deploy rbac-test argocd-install gitops-bootstrap ci-local all
