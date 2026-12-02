#!/usr/bin/env bash
# Registers the GitOps config in ArgoCD.
#   scripts/gitops-bootstrap.sh                 # uses the repoURL already in argocd/*.yaml (app-of-apps)
#   REPO_URL=<url> scripts/gitops-bootstrap.sh  # renders the manifests on the fly with another Git URL
set -euo pipefail
cd "$(dirname "$0")/.."
PLACEHOLDER="https://github.com/YOUR_GITHUB_USER/devsecops-gitops-platform.git"
render() { if [ -n "${REPO_URL:-}" ]; then sed "s#${PLACEHOLDER}#${REPO_URL}#g" "$1"; else cat "$1"; fi; }

if [ -z "${REPO_URL:-}" ] && grep -rq "YOUR_GITHUB_USER" argocd/; then
  echo "Set your repository first: scripts/set-repo-url.sh <url>   (or REPO_URL=<url> $0)"; exit 1
fi
kubectl apply -f argocd/argocd-rbac-cm.yaml
render argocd/projects.yaml | kubectl apply -f -
for app in argocd/applications/*.yaml; do render "$app" | kubectl apply -f -; done
kubectl -n argocd get appprojects,applications
