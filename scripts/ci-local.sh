#!/usr/bin/env bash
# Runs the SAME stages as .github/workflows/ci-cd.yml, locally:
#   1 lint+tests  2 Trivy fs/config  3 build  4 Trivy image gate  5 push  6 GitOps bump (git commit/push)
# Env: REGISTRY (default localhost:5001)  GITOPS_REMOTE (default: origin)  SKIP_PUSH=1  SKIP_GITOPS=1
#      PROXY_CA=/path/ca.crt (corporate proxy)  OS_PATCH=false (only if Debian mirrors are blocked)
set -euo pipefail
cd "$(dirname "$0")/.."
REGISTRY="${REGISTRY:-localhost:5001}"; IMAGE="${REGISTRY}/inventory-api"
TAG="$(date -u +%Y%m%d)-$(git rev-parse --short=7 HEAD)"
GITOPS_REMOTE="${GITOPS_REMOTE:-origin}"
REPORTS="${REPORTS:-.ci-reports}"; mkdir -p "$REPORTS"
# gate <name> <cmd...> : run a security gate, keep the full report, print one line
gate() { local n="$1"; shift
  if "$@" > "$REPORTS/$n.txt" 2>&1; then printf "  \033[32m[PASS]\033[0m %-48s report: %s\n" "$n" "$REPORTS/$n.txt"
  else cat "$REPORTS/$n.txt"; printf "  \033[31m[FAIL]\033[0m %s\n" "$n"; exit 1; fi; }
step() { printf '\n\033[1;36m==> [%s] %s\033[0m\n' "$1" "$2"; }

step 1/6 "Lint & unit tests"
( cd app
  [ -d .venv ] || python3 -m venv .venv
  .venv/bin/pip install -q --disable-pip-version-check -r requirements-dev.txt
  .venv/bin/ruff check src tests && .venv/bin/ruff format --check src tests
  .venv/bin/pytest -q -p no:warnings | tail -1 )
helm lint helm/inventory-api --strict -f helm/inventory-api/values-dev.yaml >/dev/null && echo "helm lint OK"
( cd terraform && terraform fmt -check -recursive && echo "terraform fmt OK" )

step 2/6 "Trivy fs + Trivy config (shift-left gates)"
gate trivy-fs trivy fs --config trivy.yaml --ignorefile .trivyignore --scanners vuln,secret,misconfig \
  --severity HIGH,CRITICAL --exit-code 1 --skip-dirs app/.venv,terraform/.terraform,scripts/sandbox,evidence,.ci-reports .
for f in localstack.tfvars aws.tfvars.example; do
  gate "trivy-config-terraform-${f%%.*}" trivy config --exit-code 1 --severity LOW,MEDIUM,HIGH,CRITICAL --tf-vars terraform/$f terraform/
done
ECR=123456789012.dkr.ecr.eu-west-3.amazonaws.com/devsecops-gitops/inventory-api
for env in dev prod; do
  gate "trivy-config-helm-$env" trivy config --ignorefile .trivyignore --exit-code 1 --severity LOW,MEDIUM,HIGH,CRITICAL \
    --helm-values helm/inventory-api/values-$env.yaml --helm-set image.repository=$ECR helm/inventory-api
done
gate trivy-config-k8s    trivy config --ignorefile .trivyignore --exit-code 1 --severity LOW,MEDIUM,HIGH,CRITICAL k8s/
gate trivy-config-argocd trivy config --ignorefile .trivyignore --exit-code 1 --severity LOW,MEDIUM,HIGH,CRITICAL argocd/

step 3/6 "Build ${IMAGE}:${TAG}"
BUILD_ARGS=(--build-arg "IMAGE_TAG=${TAG}" --build-arg "OS_PATCH=${OS_PATCH:-true}")
[ -n "${PROXY_CA:-}" ] && BUILD_ARGS+=(--network host --secret "id=proxy_ca,src=${PROXY_CA}" \
  --build-arg "HTTPS_PROXY=${HTTPS_PROXY:-}" --build-arg "https_proxy=${HTTPS_PROXY:-}")
docker build -q "${BUILD_ARGS[@]}" -t "${IMAGE}:${TAG}" app/

step 4/6 "Trivy image: report + GATE (fixable CRITICAL => fail)"
trivy image --config trivy.yaml --scanners vuln "${IMAGE}:${TAG}" > "$REPORTS/trivy-image-report.txt" 2>&1 || true
grep -E "^Total" "$REPORTS/trivy-image-report.txt" | sed 's/^/  report: /'
gate trivy-image-gate-critical trivy image --scanners vuln --severity CRITICAL --ignore-unfixed --exit-code 1 \
  --ignorefile .trivyignore "${IMAGE}:${TAG}"
gate sbom-cyclonedx trivy image --format cyclonedx --output "$REPORTS/sbom.cdx.json" "${IMAGE}:${TAG}"

if [ -z "${SKIP_PUSH:-}" ]; then
  step 5/6 "Push"
  docker push -q "${IMAGE}:${TAG}"
fi

if [ -z "${SKIP_GITOPS:-}" ]; then
  step 6/6 "GitOps: bump helm/inventory-api/values-dev.yaml -> ${TAG}"
  yq -i ".image.repository = \"${IMAGE}\" | .image.tag = \"${TAG}\"" helm/inventory-api/values-dev.yaml
  git add helm/inventory-api/values-dev.yaml
  git commit -q -m "chore(gitops): deploy inventory-api ${TAG} to dev"
  git push -q "${GITOPS_REMOTE}" HEAD:main
  git log --oneline -1
  echo "ArgoCD will sync inventory-api-dev (or: argocd app sync inventory-api-dev)"
fi
echo -e "\n\033[1;32mPipeline OK - ${IMAGE}:${TAG}\033[0m"
