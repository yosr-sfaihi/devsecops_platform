# CI/CD et GitOps

## 1. Pipeline `.github/workflows/ci-cd.yml`

Déclencheurs : `push` sur `main` (hors docs), `pull_request` vers `main`, `workflow_dispatch`. Permissions par défaut : `contents: read` ; chaque job n'élève que ce dont il a besoin.

```
 lint-test ─────┐
 iac-validate ──┼──▶ build-scan-push ──▶ gitops-update-dev
 trivy-iac-fs ──┘        (main uniquement pour push + bump)
```

| Job | Étapes | Gate (échec = pipeline arrêté) | Permissions |
|---|---|---|---|
| `lint-test` | ruff check/format, pytest (rapport JUnit en artefact) | Lint ou test en échec | `contents: read` |
| `iac-validate` | `terraform fmt -check`, `init -backend=false`, `validate` ; `helm lint --strict` dev/prod | Erreur de format/validation | `contents: read` |
| `trivy-iac-fs` | `trivy fs` (vuln+secret+misconfig) ; `trivy config` Terraform (2 profils), Helm (dev/prod, image ECR), `k8s/`, `argocd/` ; SARIF | Toute misconfiguration, HIGH/CRITICAL, secret | `security-events: write` |
| `build-scan-push` | buildx (cache GHA), image chargée localement, rapport Trivy, **gate CRITICAL**, SBOM, SARIF, puis login (ECR via OIDC **ou** GHCR) et push | CRITICAL corrigeable | `packages: write`, `id-token: write` |
| `gitops-update-dev` | `yq` met à jour `image.repository` et `image.tag` dans `values-dev.yaml`, commit `[skip ci]`, push | — | `contents: write` (**aucun accès cluster**) |

**Ordre garanti** : l'image n'est poussée qu'après le succès de *tous* les gates ; le tag n'est déclaré dans Git qu'après le push.

**Tag immuable** : `AAAAMMJJ-<sha7>` (ex. `20261202-fd42ad4`) — lien direct avec le commit, compatible ECR `IMMUTABLE`.

### Registry : ECR ou GHCR

| Variables de dépôt définies | Registry | Authentification |
|---|---|---|
| `AWS_ROLE_ARN`, `ECR_REGISTRY` (+ `AWS_REGION`) | Amazon ECR | `aws-actions/configure-aws-credentials` (OIDC → rôle `…-ci-pipeline`) |
| aucune | `ghcr.io/<owner>/inventory-api` | `GITHUB_TOKEN` |

### Promotion en production `.github/workflows/promote-prod.yml`

Déclenchement manuel → copie l'image de `values-dev.yaml` vers `values-prod.yaml` → ouvre une **Pull Request** (revue obligatoire) → après merge, un *release manager* lance `argocd app sync inventory-api-prod`.

## 2. Pipeline local `scripts/ci-local.sh`

Exécute **les mêmes gates** que GitHub Actions, sur la VM :

```bash
make ci-local                       # tout, avec push et commit GitOps vers 'origin'
SKIP_GITOPS=1 make ci-local         # sans commit Git
GITOPS_REMOTE=mon-remote make ci-local
PROXY_CA=/etc/ssl/corp-ca.crt make ci-local    # derrière un proxy d'entreprise
```

Les rapports complets sont écrits dans `.ci-reports/` (ignoré par Git) ; la console n'affiche qu'une ligne PASS/FAIL par gate.

## 3. GitOps avec ArgoCD

### 3.1 Réconciliation

ArgoCD interroge le dépôt (toutes les 3 min par défaut, ou via webhook), rend le chart Helm avec les fichiers de valeurs de l'environnement, compare au cluster et applique la différence.

| Option | Dev | Prod | Effet |
|---|---|---|---|
| `automated` | oui | **non** | Déploiement automatique à chaque commit |
| `prune` | oui | — | Ressource supprimée de Git ⇒ supprimée du cluster |
| `selfHeal` | oui | — | Modification manuelle (`kubectl edit`) ⇒ annulée |
| `ignoreDifferences /spec/replicas` | oui | oui | Laisse le HPA / un `kubectl scale` d'urgence agir |
| `retry` | 5 essais, backoff | — | Résilience (ex. namespace pas encore créé) |
| `ApplyOutOfSyncOnly`, `PruneLast` | oui | oui | Syncs plus rapides et plus sûrs |

### 3.2 Rollback

- **GitOps** : `git revert <commit-du-bump>` → ArgoCD redéploie la version précédente.
- **ArgoCD** : `argocd app rollback inventory-api-dev <id>` (désactive temporairement l'auto-sync).
- **Helm (sans ArgoCD)** : `helm rollback inventory-api <révision>` — démontré dans `evidence/logs/32-rolling-update.log`.

### 3.3 Déploiement sans interruption

`maxUnavailable: 0`, `maxSurge: 1`, readiness probe et PDB garantissent qu'un pod n'est retiré qu'une fois son remplaçant prêt. Mesure réelle pendant une mise à jour : **222 requêtes, 0 échec** (`evidence/logs/32-rolling-update.log`).

## 4. Ce qui a été testé ici et ce qui reste à faire chez vous

| Élément | Testé dans ce projet | Chez vous |
|---|---|---|
| Workflows GitHub Actions | Syntaxe et expressions validées par `actionlint` ; mêmes étapes exécutées par `ci-local.sh` | S'exécutent dès le push sur votre compte |
| ArgoCD | Installé, AppProjects et RBAC appliqués, Applications validées par l'API server (`--dry-run=server`), politique RBAC testée | `set-repo-url.sh` puis `gitops-bootstrap` : sync réelle depuis votre dépôt |
| Déploiement | Helm direct + rolling update + rollback | Identique, piloté par ArgoCD |

Aucune synchronisation depuis un dépôt Git distant n'a été réalisée dans l'environnement d'exécution (aucun compte GitHub utilisé, pas de serveur Git exposé).
