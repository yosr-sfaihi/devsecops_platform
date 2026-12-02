#!/usr/bin/env bash
# Replaces the placeholder Git URL in argocd/*.yaml with YOUR repository URL.
#   scripts/set-repo-url.sh https://github.com/<you>/devsecops-gitops-platform.git
set -euo pipefail
NEW="${1:?usage: $0 <git-repo-url>}"
OLD="https://github.com/YOUR_GITHUB_USER/devsecops-gitops-platform.git"
grep -rl "$OLD" argocd/ | xargs -r sed -i "s#${OLD}#${NEW}#g"
grep -rn "repoURL\|sourceRepos" -A1 argocd/ | grep -v "^--" | head -20
