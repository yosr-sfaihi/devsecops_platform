# Architecture

## 1. Vue d'ensemble

Le projet relie quatre boucles :

1. **Boucle de développement** : le code de l'API est testé (pytest) et analysé (ruff).
2. **Boucle d'intégration continue sécurisée** : chaque commit traverse des *gates* Trivy avant qu'une image ne soit publiée.
3. **Boucle GitOps** : l'état désiré du cluster (chart Helm + valeurs par environnement) vit dans Git ; ArgoCD le réconcilie en continu.
4. **Boucle d'infrastructure** : Terraform décrit le socle AWS (réseau, identité, chiffrement, registry, cluster).

```
 Développeur ──push──▶ GitHub ──▶ GitHub Actions
                                   │ 1 lint + tests (ruff, pytest, terraform validate, helm lint)
                                   │ 2 Trivy fs + Trivy config           ── échec ⇒ STOP
                                   │ 3 docker build (multi-stage)
                                   │ 4 Trivy image (CRITICAL corrigeable) ── échec ⇒ STOP
                                   │ 5 push (tag immuable AAAAMMJJ-sha)  ──▶ ECR / GHCR
                                   │ 6 commit "values-dev.yaml: tag"     ──▶ GitHub
                                   ▼
                             ArgoCD (dans le cluster) ── pull Git ── helm template ── kubectl apply
                                   │
                                   ▼
            Kubernetes : namespace inventory-dev (PSA restricted, quota, NetworkPolicy, RBAC)
                         Deployment inventory-api (non-root, read-only FS, probes) ──IRSA──▶ S3 (KMS)
```

## 2. Composants

### 2.1 Application `app/`

| Élément | Choix | Pourquoi |
|---|---|---|
| Framework | FastAPI + Uvicorn | Léger, typé (Pydantic), documentation OpenAPI automatique (`/docs`). |
| Endpoints | `/healthz` (liveness), `/readyz` (readiness), `/version`, CRUD `/api/v1/items`, `/api/v1/stats` | Démontre probes et versioning (le tag d'image est exposé par `/version`). |
| Stockage | En mémoire, thread-safe | Garde la démo autonome ; l'accès S3 via IRSA est préparé côté IAM. |
| Tests | 9 tests unitaires + `scripts/smoke_test.sh` (6 vérifications HTTP) + `helm test` | Couvre unitaire, conteneur, et in-cluster. |

**Dockerfile** (`app/Dockerfile`) :

- *multi-stage* : le stage `builder` crée un virtualenv, le stage `runtime` ne copie que ce virtualenv et le code ;
- base `python:3.13-slim-trixie` (Debian 13) ; `apt-get upgrade` pour patcher l'OS (échec du build si l'index ne se télécharge pas) ;
- `pip`, `setuptools`, `wheel` supprimés de l'image finale (moins de CVE, pas de gestionnaire de paquets à l'exécution) ;
- utilisateur dédié `app` (UID/GID 10001), `USER 10001:10001` ;
- `HEALTHCHECK` en Python pur (pas de curl/wget dans l'image) ;
- support proxy d'entreprise via *secret BuildKit* (le CA n'est jamais écrit dans une couche).

### 2.2 Infrastructure `terraform/`

Une **racine unique** pilote LocalStack ou AWS grâce à `use_localstack` : quand la variable vaut `true`, chaque endpoint du provider pointe vers `http://localhost:4566` et des identifiants factices sont utilisés ; sinon les endpoints sont `null` (valeurs AWS par défaut) et les identifiants viennent de l'environnement (profil, SSO, OIDC).

| Module | Ressources | Points de sécurité |
|---|---|---|
| `network` | VPC /16, 2 subnets publics + 2 privés (2 AZ), IGW, route tables, NAT optionnel, **VPC Flow Logs** → CloudWatch | SG par défaut **verrouillé** (0 règle), pas d'IP publique automatique, logs chiffrés KMS, rétention 90 j. |
| `storage` | Clé **KMS** (rotation), buckets S3 `app-data`, `tfstate`, `access-logs`, table **DynamoDB** de lock | Chiffrement SSE-KMS, *Block Public Access*, versioning, *BucketOwnerEnforced*, journalisation d'accès, **refus de tout accès non-TLS**, PITR DynamoDB. |
| `iam` | Permissions boundary, OIDC GitHub, rôles CI / deployer / app (IRSA) / EKS cluster / EKS node | Moindre privilège, aucune clé statique, MFA pour le deployer, boundary anti-escalade. |
| `registry` (`enable_ecr`) | ECR, lifecycle policy, repository policy | Tags **IMMUTABLE**, *scan on push*, chiffrement KMS, push réservé au rôle CI, pull réservé aux nœuds. |
| `eks` (`enable_eks`) | Cluster EKS, node group, access entry | Endpoint **privé** par défaut, secrets chiffrés KMS, 5 types de logs du control plane, `authentication_mode = API`, pas d'admin implicite du créateur. |

Dépendances entre modules : `storage` (KMS) → `network`, `iam`, `registry`, `eks` ; `iam` ↔ `eks` (le rôle IRSA utilise l'issuer OIDC du cluster, le cluster utilise les rôles IAM — sans cycle au niveau des ressources).

### 2.3 Kubernetes `helm/` et `k8s/`

**Chart `helm/inventory-api`** : Deployment, Service, ServiceAccount (annotation IRSA), Role/RoleBinding, ConfigMap, NetworkPolicy, PodDisruptionBudget, HPA (prod), test Helm.

| Fichier de valeurs | Usage |
|---|---|
| `values.yaml` | Valeurs par défaut sûres (durcissement, probes, ressources). |
| `values-dev.yaml` | 2 réplicas, logs debug ; **tag mis à jour par la CI**. |
| `values-prod.yaml` | 3 réplicas, HPA 3→10, PDB `minAvailable: 2`, anti-affinité, ressources plus élevées. |

**`k8s/platform/`** (géré par l'application ArgoCD `platform`) : namespaces avec **Pod Security Admission `restricted`**, ResourceQuota + LimitRange, RBAC humains (deployer, viewer).

### 2.4 GitOps `argocd/`

| Objet | Rôle |
|---|---|
| `AppProject platform` | Peut créer des ressources *cluster-scoped* limitées : Namespace, ClusterRole, ClusterRoleBinding. |
| `AppProject inventory` | Uniquement des ressources *namespaced* listées explicitement, dans `inventory-dev`/`inventory-prod`, **Secrets interdits**. |
| `Application platform` | `k8s/platform`, auto-sync + prune + self-heal. |
| `Application inventory-api-dev` | Chart Helm + `values-dev.yaml`, auto-sync + prune + self-heal. |
| `Application inventory-api-prod` | Chart Helm + `values-prod.yaml`, **sync manuelle**. |
| `root-app.yaml` | *App-of-apps* : seul objet appliqué à la main. |
| `argocd-rbac-cm.yaml` | RBAC ArgoCD : lecture seule par défaut, développeurs = sync dev, release managers = sync dev+prod. |

## 3. Choix d'architecture et alternatives

| Décision | Alternative écartée | Justification |
|---|---|---|
| GitOps **pull** (ArgoCD) | `kubectl/helm` depuis la CI (*push*) | La CI ne détient aucun credential cluster ; Git est l'unique source de vérité ; drift corrigé automatiquement. |
| OIDC GitHub → rôle IAM | Clés d'accès IAM en secret GitHub | Pas de secret long terme, identifiants valides 1 h, condition sur le dépôt **et** la branche. |
| Tags d'image immuables `AAAAMMJJ-sha` | `latest` | Traçabilité commit ↔ image ↔ déploiement, rollback déterministe, ECR `IMMUTABLE`. |
| Gate image sur CRITICAL **corrigeables** | Bloquer toute CVE | Bloque ce qui est actionnable sans paralyser la livraison ; HIGH visibles dans le rapport et SARIF. |
| Une racine Terraform + toggles | Deux racines séparées LocalStack/AWS | Même code testé localement et déployé en réel ; pas de divergence. |
| kind (VM) / k3s (bac à sable) | minikube | Démarrage rapide, compatible CI ; k3s utilisé là où les conteneurs imbriqués sont impossibles. |
