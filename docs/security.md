# Sécurité : IAM, Kubernetes RBAC, Trivy et durcissement

## 1. Modèle de menaces (résumé)

| Menace | Contrôle | Où |
|---|---|---|
| Image contenant une CVE critique | Gate Trivy image (`CRITICAL` corrigeable ⇒ échec) | CI étape 3, `scripts/ci-local.sh` |
| Dépendance vulnérable ou secret commité | `trivy fs` (vuln + secret) | CI étape 2 |
| Mauvaise configuration cloud/K8s (bucket public, root, endpoint public…) | `trivy config` sur Terraform, Helm, K8s, ArgoCD | CI étape 2 |
| Vol des identifiants de la CI | OIDC (pas de clé), rôle limité à **un** dépôt ECR, aucun accès cluster | `terraform/modules/iam` |
| Escalade de privilèges IAM | Permissions boundary (Deny `iam:*`, `organizations:*`, `sts:AssumeRole`) | `terraform/modules/iam` |
| Pod compromis | Non-root, FS lecture seule, `drop: ALL`, seccomp, pas de token SA, NetworkPolicy | `helm/inventory-api` |
| Déploiement d'un pod privilégié | Pod Security Admission `restricted` (enforce) | `k8s/platform/namespaces.yaml` |
| Modification manuelle du cluster | RBAC sans `patch deployments` + ArgoCD self-heal | `k8s/platform`, `argocd/` |
| Fuite de données au repos | KMS partout (S3, DynamoDB, CloudWatch, ECR, secrets EKS) | `terraform/modules/storage` |

## 2. AWS IAM : moindre privilège

### 2.1 Les rôles

| Rôle | Qui l'assume | Ce qu'il peut faire | Ce qu'il ne peut **pas** faire |
|---|---|---|---|
| `…-ci-pipeline` | GitHub Actions via **OIDC**, uniquement `repo:<owner>/<repo>:ref:refs/heads/main` | `ecr:GetAuthorizationToken` + push/pull sur **le** dépôt `devsecops-gitops/inventory-api`, KMS sur la clé de la plateforme | Autre dépôt ECR, supprimer un dépôt, EKS, S3, IAM… |
| `…-k8s-deployer` | Un humain du compte **avec MFA** | `eks:DescribeCluster` sur **le** cluster (construire un kubeconfig). Les droits Kubernetes viennent du RBAC (groupe `inventory-deployers` via *EKS access entry*) | Supprimer le cluster, pousser des images… |
| `…-app-inventory-api` | ServiceAccount `inventory-dev/inventory-api` via **IRSA** | `s3:GetObject/PutObject` sous `inventory/*`, `s3:ListBucket` limité au préfixe, KMS decrypt/generate | Lire hors préfixe, supprimer des objets, autre service |
| `…-eks-cluster`, `…-eks-node` | Services EKS / EC2 | Politiques managées AWS requises par EKS | — |
| `…-vpc-flow-logs` | Service VPC Flow Logs | Écrire dans **son** log group | — |

### 2.2 Permissions boundary

Les rôles CI, deployer et app ont une *permissions boundary* : la permission effective est l'**intersection** entre les politiques du rôle et la boundary. La boundary :

- n'autorise qu'une liste de services (ECR, EKS en lecture, S3 objet, KMS, logs, EC2 describe/ENI, STS identity) ;
- **refuse explicitement** `iam:*`, `organizations:*`, `account:*`, `sts:AssumeRole`.

Démonstration exécutée (`evidence/logs/17b-iam-boundary-demo.log`) : une politique `Action:* Resource:*` ajoutée par erreur au rôle CI ne permet toujours ni `iam:CreateUser`, ni `iam:AttachRolePolicy`, ni `s3:DeleteBucket`.

### 2.3 Tests automatisés

```bash
scripts/iam-least-privilege-test.sh                  # LocalStack : évaluateur de politiques
scripts/iam-least-privilege-test.sh --simulator aws  # AWS réel : simulateur IAM officiel
```

15 cas (autorisations attendues **et** refus attendus) sur les politiques **réellement déployées**.

> LocalStack Community n'évalue que des ARN exacts dans `iam:SimulatePrincipalPolicy` (le moindre joker `*` donne un refus). `scripts/iam_policy_eval.py` lit les politiques déployées via l'API IAM et applique la logique AWS (jokers, Deny explicite prioritaire, intersection avec la boundary). Sur AWS réel, utilisez l'option `--simulator`.

## 3. Kubernetes RBAC

| Sujet | Type de liaison | Droits |
|---|---|---|
| Groupe `inventory-deployers` | `Role inventory-deployer` + `RoleBinding` (dev) | get/list/watch workloads, pods, services, configmaps, events ; `pods/log` ; `deployments/scale` (urgence) |
| Groupe `inventory-deployers` / `inventory-viewers` | `ClusterRole inventory-viewer` + `RoleBinding` (dev, prod) | Lecture seule, **sans Secrets ni logs** |
| Groupes ci-dessus | `ClusterRole namespace-lister` + `ClusterRoleBinding` | `get/list namespaces` uniquement |
| ServiceAccount `inventory-api` | `Role` + `RoleBinding` (chart Helm) | `get` sur **sa** ConfigMap (`resourceNames`) ; token non monté (`automountServiceAccountToken: false`) |

**Volontairement absent pour les humains** : `secrets`, `pods/exec`, `delete`, `patch deployments` (toute modification passe par Git et ArgoCD, qui annule la dérive), `rolebindings` (pas d'auto-escalade).

Vérification : `scripts/rbac-test.sh` (24 cas `kubectl auth can-i` avec impersonation, sous-ressources `--subresource=log|exec|scale`) et `evidence/logs/27b-rbac-enforcement.log` (vraies requêtes refusées par l'API server).

### RBAC GitOps (ArgoCD)

- **AppProject** `inventory` : destinations limitées, liste blanche de types, `Secret` interdit, aucune ressource cluster-scoped.
- **argocd-rbac-cm** : `policy.default: role:readonly` ; `inventory-developers` → sync **dev** uniquement ; `inventory-release-managers` → sync dev + prod ; personne ne peut supprimer une application. Validé par `argocd admin settings rbac validate/can`.

## 4. Trivy : politique et intégration

### 4.1 Les trois cibles

| Cible | Commande | Gate | Résultat obtenu |
|---|---|---|---|
| Image | `trivy image --severity CRITICAL --ignore-unfixed --exit-code 1` | CRITICAL corrigeable | 0 CRITICAL ; HIGH : 10 → 1 après remédiation |
| IaC / manifests | `trivy config --exit-code 1` (LOW→CRITICAL) | Toute misconfiguration | 0 (après correction d'un **CRITICAL** EKS public et de 2 constats K8s) |
| Dépôt | `trivy fs --scanners vuln,secret,misconfig --severity HIGH,CRITICAL --exit-code 1` | HIGH/CRITICAL + secrets | 0 |

Compléments : **SBOM CycloneDX** de chaque image, rapports **SARIF** envoyés dans GitHub *Code scanning*.

### 4.2 Remédiations réalisées (traçables dans `evidence/`)

1. **Image 1.0.0 → 1.1.0** : FastAPI 0.115 → 0.165 (Starlette 0.46 → 1.10, 3 CVE HIGH), base Debian 12 → 13, suppression de pip/setuptools, `apt-get update --error-on=any` (l'ancien Dockerfile échouait **silencieusement** à patcher l'OS).
2. **Terraform** : `AVD-AWS-0040` (CRITICAL) — l'exemple AWS ouvrait l'endpoint public EKS → endpoint privé par défaut.
3. **Helm** : `KSV-0110` — `namespace` explicite dans chaque template.
4. **RBAC** : `KSV-0048` — retrait du `patch deployments` du deployer.

### 4.3 Exceptions (`.trivyignore`)

Chaque exception est justifiée et revue :

- `AVD-KSV-0032/0033` : contrôles propres aux registres Azure/GCR, sans objet sur AWS (l'équivalent ECR `KSV-0035` est actif) ;
- `AVD-KSV-0039/0040` : LimitRange et ResourceQuota existent (`k8s/platform/quotas.yaml`) mais Trivy analyse fichier par fichier ;
- `AVD-AWS-0089` (en ligne dans le code) : le bucket de logs d'accès ne peut pas se journaliser lui-même.

### 4.4 Limite connue

L'image construite dans le bac à sable d'exécution conserve **1 HIGH** (`libzstd1`, correctif `deb13u1`) : le proxy du bac à sable bloque `deb.debian.org`, d'où `OS_PATCH=false`. Sur une VM avec accès Internet, `OS_PATCH=true` (défaut) installe le correctif.

## 5. Durcissement des workloads

| Mesure | Valeur |
|---|---|
| `runAsNonRoot` / `runAsUser` | `true` / `10001` |
| `readOnlyRootFilesystem` | `true` (+ `emptyDir` `/tmp` limité à 16 Mi) |
| `allowPrivilegeEscalation` | `false` |
| `capabilities.drop` | `["ALL"]` |
| `seccompProfile` | `RuntimeDefault` |
| Token ServiceAccount | non monté |
| Probes | startup, liveness `/healthz`, readiness `/readyz` |
| Ressources | requests/limits définis + LimitRange + ResourceQuota |
| Réseau | NetworkPolicy : ingress port 8080 depuis le namespace (et l'ingress-controller), egress DNS uniquement |
| Disponibilité | `maxUnavailable: 0`, PDB, HPA (prod) |
