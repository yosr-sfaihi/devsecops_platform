# DevSecOps GitOps Platform — AWS · Terraform · Kubernetes · Helm · ArgoCD · Trivy

> Plateforme de livraison logicielle **sécurisée de bout en bout** : une API conteneurisée est testée, scannée par **Trivy**, poussée dans un registry, puis déployée sur **Kubernetes** par **ArgoCD** (GitOps) à partir d'un chart **Helm** durci. L'infrastructure AWS (VPC, IAM à moindre privilège, KMS, S3, DynamoDB, ECR, EKS) est décrite en **Terraform** modulaire et testée localement sur **LocalStack**.

![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=githubactions&logoColor=white)
![IaC](https://img.shields.io/badge/IaC-Terraform%201.10-7B42BC?logo=terraform&logoColor=white)
![K8s](https://img.shields.io/badge/Kubernetes-1.31-326CE5?logo=kubernetes&logoColor=white)
![Helm](https://img.shields.io/badge/Helm-3.17-0F1689?logo=helm&logoColor=white)
![ArgoCD](https://img.shields.io/badge/GitOps-ArgoCD%202.14-EF7B4D?logo=argo&logoColor=white)
![Trivy](https://img.shields.io/badge/Security-Trivy%200.62-1904DA?logo=aqua&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-LocalStack%20%7C%20real-FF9900?logo=amazonaws&logoColor=white)

---

## Points clés pour un recruteur

| Domaine | Ce qui est démontré (et **exécuté réellement** — voir `evidence/`) |
|---|---|
| **CI/CD** | Pipeline GitHub Actions en 4 étapes à gates bloquants : lint/tests → Trivy IaC + FS → build + Trivy image → push → bump GitOps. Validé par `actionlint`, rejoué localement par `scripts/ci-local.sh`. |
| **Sécurité supply-chain** | Trivy sur l'**image** (gate CRITICAL), l'**IaC** (Terraform, Helm, K8s, ArgoCD), le **dépôt** (dépendances, secrets, misconfig). SBOM CycloneDX. Remédiation documentée : **10 HIGH → 1**. |
| **AWS IAM** | Rôles à moindre privilège (CI via **OIDC GitHub**, sans clé statique ; IRSA pour l'app ; deployer avec MFA), **permissions boundary** anti-escalade, matrice de 15 tests automatisés. |
| **Kubernetes RBAC** | Role/ClusterRole/RoleBinding/ClusterRoleBinding restrictifs, ServiceAccount applicatif limité à **sa** ConfigMap, matrice de 24 tests `kubectl auth can-i`. |
| **Durcissement K8s** | Pod Security Admission `restricted`, non-root, FS en lecture seule, `drop: ALL`, seccomp, NetworkPolicy zero-trust, quotas, PDB, probes. |
| **IaC** | Terraform modulaire (network, iam, storage, registry, eks), variables validées, outputs, bascule **LocalStack ↔ AWS** par une seule variable, 56 ressources appliquées, idempotence vérifiée. |
| **GitOps** | ArgoCD : AppProjects (frontière RBAC), app-of-apps, dev en auto-sync/self-heal/prune, prod en sync manuelle, RBAC ArgoCD testé. |
| **Fiabilité** | Rolling update **zero-downtime mesuré** (222 requêtes, 0 échec), rollback Helm. |

---

## Architecture

```mermaid
flowchart LR
  dev([Développeur]) -->|git push / PR| gh[(GitHub repo)]

  subgraph CI["GitHub Actions - ci-cd.yml"]
    direction TB
    a[Lint ruff + pytest<br/>terraform validate + helm lint] --> b[Trivy fs + Trivy config<br/>deps, secrets, Terraform, Helm, K8s]
    b --> c[docker build multi-stage]
    c --> d{Trivy image<br/>CRITICAL corrigeable ?}
    d -- oui --> x[[Pipeline bloqué]]
    d -- non --> e[Push image<br/>tag immuable]
    e --> f[Bump values-dev.yaml<br/>commit GitOps]
  end

  gh --> CI
  e -->|OIDC -> rôle IAM CI| ecr[(Amazon ECR<br/>scan on push, KMS)]
  f --> gh

  subgraph AWS["AWS (Terraform) - LocalStack en local"]
    vpc[VPC 2 AZ<br/>flow logs] --- eks[EKS<br/>endpoint privé, secrets KMS]
    iam[IAM moindre privilège<br/>+ permissions boundary] --- eks
    s3[(S3 chiffré KMS<br/>+ DynamoDB lock)]
  end

  subgraph K8S["Cluster Kubernetes"]
    argo[ArgoCD] -->|helm template + apply| app[inventory-api<br/>Deployment durci]
    app --- np[NetworkPolicy<br/>RBAC / PSA restricted]
  end

  argo -->|pull Git| gh
  app -->|pull image| ecr
  app -->|IRSA| s3
```

**Principe clé : modèle *pull*.** La CI n'a **aucun accès au cluster** : elle ne peut que pousser une image dans *un* dépôt ECR et commiter un tag. C'est ArgoCD, dans le cluster, qui tire l'état désiré depuis Git. Surface d'attaque réduite, audit trail complet dans Git, rollback = `git revert`.

Détails : [docs/architecture.md](docs/architecture.md)

---

## Stack

| Couche | Outils |
|---|---|
| Application | Python 3.13, FastAPI, Uvicorn, pytest, ruff |
| Conteneur | Docker multi-stage, Debian 13 slim, utilisateur non-root (UID 10001), HEALTHCHECK |
| Sécurité | Trivy (image, fs, config, secret, SBOM), IAM policy evaluation, `kubectl auth can-i` |
| IaC | Terraform 1.10 + provider AWS 5.x, LocalStack 4.10 Community |
| Orchestration | Kubernetes 1.31 (kind sur VM, k3s dans le bac à sable d'exécution), Helm 3.17 |
| GitOps | ArgoCD 2.14 (AppProject, Application, app-of-apps, RBAC) |
| CI/CD | GitHub Actions (+ `scripts/ci-local.sh`, `Makefile`) |

---

## Structure du dépôt

```
.
├── app/                      # API FastAPI, Dockerfile multi-stage, tests unitaires + smoke test
├── terraform/                # Racine Terraform (LocalStack <-> AWS) + modules/
│   └── modules/{network,iam,storage,registry,eks}
├── helm/inventory-api/       # Chart Helm durci + values.yaml / values-dev.yaml / values-prod.yaml
├── k8s/platform/             # Namespaces (PSA restricted), quotas, RBAC (deployer, viewer)
├── argocd/                   # AppProjects, Applications (dev/prod/platform), root app, RBAC ArgoCD
├── .github/workflows/        # ci-cd.yml (pipeline) + promote-prod.yml (promotion par PR)
├── scripts/                  # setup lab, CI locale, tests IAM / RBAC, bootstrap GitOps
├── docs/                     # Documentation détaillée
├── evidence/                 # Journaux d'exécution réels, captures, SBOM
├── trivy.yaml / .trivyignore # Politique Trivy centrale + exceptions justifiées
└── Makefile                  # Point d'entrée unique (`make help`)
```

---

## Démarrage rapide (VM Linux)

Prérequis : Docker, Terraform ≥ 1.6, kubectl, Helm 3, Trivy, AWS CLI, kind, yq, Python 3.12+. Vérification : `make tools-check`.

```bash
git clone https://github.com/YOUR_GITHUB_USER/devsecops-gitops-platform.git
cd devsecops-gitops-platform

make env-up                       # LocalStack + registry local + cluster kind
make test                         # tests unitaires
make scan-fs scan-iac             # Trivy dépôt + IaC
make build scan-image push        # image + gate Trivy + push (localhost:5001)
make tf-init tf-plan tf-apply     # infrastructure AWS sur LocalStack
make iam-test                     # matrice moindre privilège IAM
make k8s-platform helm-deploy     # namespaces/RBAC + déploiement Helm + helm test
make rbac-test                    # matrice kubectl auth can-i
make argocd-install               # ArgoCD
scripts/set-repo-url.sh https://github.com/<vous>/devsecops-gitops-platform.git
make gitops-bootstrap             # AppProjects + Applications -> ArgoCD synchronise
make ci-local                     # pipeline complet en local (build -> scan -> push -> bump Git)
```

Guide pas-à-pas complet : [docs/getting-started.md](docs/getting-started.md)

---

## Sécurité en un coup d'œil

- **Trivy** — 3 cibles, 3 gates : image (`CRITICAL` corrigeable ⇒ échec), IaC (`LOW→CRITICAL` ⇒ échec, deux profils Terraform), dépôt (`HIGH/CRITICAL` + secrets ⇒ échec). Exceptions uniquement dans `.trivyignore`, **justifiées et datées**.
- **IAM** — CI : `ecr:*Push*` sur **un** dépôt, rien d'autre (pas d'accès cluster). App : `s3:Get/Put` sous `inventory/*` d'**un** bucket via IRSA. Deployer : `eks:DescribeCluster` + MFA. **Permissions boundary** : même une politique `*:*` ajoutée par erreur ne permet aucune action IAM.
- **RBAC** — deployer : lecture + logs + scale d'urgence en dev, lecture seule en prod, ni Secrets ni exec ; viewer : lecture seule sans logs ni Secrets ; app : `get` sur **sa** ConfigMap uniquement.

Détails : [docs/security.md](docs/security.md)

---

## LocalStack ↔ AWS réel

Une seule racine Terraform, un seul interrupteur :

```bash
terraform plan -var-file=localstack.tfvars          # LocalStack (use_localstack = true)
cp aws.tfvars.example aws.tfvars && terraform plan -var-file=aws.tfvars   # AWS réel (ECR + EKS activés)
```

Voir [docs/localstack-vs-aws.md](docs/localstack-vs-aws.md).

---

## Preuves d'exécution

Toutes les étapes ont été **réellement exécutées en CLI** ; les sorties brutes sont dans [`evidence/logs/`](evidence/logs/) et rassemblées dans `preuves-execution-captures.pdf`.

## Documentation

| Document | Contenu |
|---|---|
| [docs/getting-started.md](docs/getting-started.md) | Installation et rejeu pas-à-pas, vérifications attendues |
| [docs/architecture.md](docs/architecture.md) | Composants, flux, choix techniques |
| [docs/security.md](docs/security.md) | IAM, RBAC, Trivy, durcissement, modèle de menaces |
| [docs/cicd-gitops.md](docs/cicd-gitops.md) | Pipeline, gates, promotion, ArgoCD |
| [docs/localstack-vs-aws.md](docs/localstack-vs-aws.md) | Différences et bascule vers un vrai compte AWS |
| [docs/troubleshooting.md](docs/troubleshooting.md) | FAQ et dépannage (incluant les problèmes réellement rencontrés) |

## Licence

MIT
