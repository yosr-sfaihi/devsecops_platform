# Guide de démarrage pas-à-pas (VM Linux)

Ce guide permet de rejouer **tout le projet de zéro** sur une VM Linux (Ubuntu 22.04/24.04 recommandée, 4 vCPU, 8 Go RAM minimum, 30 Go disque). Chaque étape indique la commande exacte et **le résultat attendu**.

> Convention : toutes les commandes se lancent depuis la racine du dépôt, sauf mention contraire.

---

## 0. Prérequis : installer les outils

Vérifier ce qui est déjà présent :

```bash
for t in docker terraform kubectl helm trivy aws kind yq git python3; do
  command -v $t >/dev/null && echo "OK   $t" || echo "MISS $t"; done
```

Installer uniquement ce qui manque (versions utilisées et testées dans ce projet) :

```bash
# Docker (si absent) puis autoriser l'utilisateur courant
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER && newgrp docker

# Terraform 1.10.5
curl -fsSLo /tmp/tf.zip https://releases.hashicorp.com/terraform/1.10.5/terraform_1.10.5_linux_amd64.zip
sudo unzip -o /tmp/tf.zip terraform -d /usr/local/bin

# kubectl (dernière stable)
curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/$(curl -sL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -m755 /tmp/kubectl /usr/local/bin/kubectl

# Helm 3
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# kind 0.27
curl -fsSLo /tmp/kind https://github.com/kubernetes-sigs/kind/releases/download/v0.27.0/kind-linux-amd64
sudo install -m755 /tmp/kind /usr/local/bin/kind

# Trivy 0.62.1
curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sudo sh -s -- -b /usr/local/bin v0.62.1

# yq (mikefarah) 4.45
sudo curl -fsSLo /usr/local/bin/yq https://github.com/mikefarah/yq/releases/download/v4.45.4/yq_linux_amd64 && sudo chmod +x /usr/local/bin/yq

# AWS CLI v2
curl -fsSLo /tmp/awscliv2.zip https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip
unzip -q /tmp/awscliv2.zip -d /tmp && sudo /tmp/aws/install

# ArgoCD CLI (optionnel mais recommandé)
sudo curl -fsSLo /usr/local/bin/argocd https://github.com/argoproj/argo-cd/releases/download/v2.14.11/argocd-linux-amd64 && sudo chmod +x /usr/local/bin/argocd

# Python venv
sudo apt-get install -y python3-venv make
```

**Attendu :** `make tools-check` affiche `OK` pour chaque outil.

---

## 1. Récupérer le projet

```bash
git clone https://github.com/YOUR_GITHUB_USER/devsecops-gitops-platform.git
cd devsecops-gitops-platform
make help
```

---

## 2. Démarrer le laboratoire local

```bash
make env-up        # = scripts/setup-local-env.sh
```

Le script démarre :

| Composant | Rôle | Vérification |
|---|---|---|
| `localstack` (4.10 Community) | Émule l'API AWS sur `http://localhost:4566` | `curl -s localhost:4566/_localstack/health` |
| `kind-registry` (registry:2) | Registry d'images (équivalent ECR) sur `localhost:5001` | `curl -s localhost:5001/v2/_catalog` |
| cluster kind `devsecops` | Kubernetes local (équivalent EKS) | `kubectl get nodes` → `Ready` |

> **Pourquoi LocalStack 4.10 ?** Depuis 2026, l'image `localstack/localstack:latest` exige un jeton (`LOCALSTACK_AUTH_TOKEN`). La version 4.10 Community fonctionne sans compte. Si vous avez un jeton (LocalStack Pro), exportez `LOCALSTACK_AUTH_TOKEN` et `LOCALSTACK_IMAGE=localstack/localstack:latest` : ECR et EKS deviennent alors disponibles (`enable_ecr = true`, `enable_eks = true`).

---

## 3. Application : lint et tests

```bash
make test
make lint
```

**Attendu :** `9 passed` et `All checks passed!`.

Lancer l'API en local (hors conteneur) si besoin :

```bash
cd app && .venv/bin/uvicorn inventory_api.main:app --app-dir src --port 8080
# autre terminal : curl localhost:8080/version ; ouvrir http://localhost:8080/docs (Swagger)
```

---

## 4. Sécurité « shift-left » : Trivy sur le dépôt et l'IaC

```bash
make scan-fs       # dépendances Python, secrets, Dockerfile, manifests
make scan-iac      # Terraform (profils LocalStack ET AWS complet), Helm, k8s/, argocd/
```

**Attendu :** chaque commande termine avec le code 0 et des tableaux `Misconfigurations: 0`.
Un échec (code 1) signifie qu'un problème a été introduit : lire le tableau, corriger, relancer.

---

## 5. Image Docker : build, scan, push

```bash
make build TAG=1.1.0
make run   TAG=1.1.0      # conteneur durci + 6 smoke tests
make scan-image TAG=1.1.0 # rapport HIGH/CRITICAL + gate CRITICAL
make push  TAG=1.1.0
make sbom  TAG=1.1.0      # sbom.cdx.json (CycloneDX)
```

**Attendu :**

- `docker inspect` → `User=10001:10001`, `Healthcheck=[CMD python -m inventory_api.healthcheck]` ;
- `docker ps` → `(healthy)` ;
- gate Trivy → code 0 (aucune CRITICAL corrigeable) ;
- `curl -s localhost:5001/v2/inventory-api/tags/list` → `{"name":"inventory-api","tags":["1.1.0"]}`.

> Derrière un proxy d'entreprise : `scripts/ci-local.sh` accepte `PROXY_CA=/chemin/ca.crt` (le certificat est passé en *secret BuildKit*, jamais écrit dans l'image).

---

## 6. Infrastructure AWS avec Terraform (LocalStack)

```bash
make tf-init
make tf-validate
make tf-plan         # Plan: 56 to add
make tf-apply        # Apply complete! Resources: 56 added
```

Vérifier avec l'AWS CLI (wrapper qui cible LocalStack avec des identifiants factices) :

```bash
scripts/aws-local.sh ec2 describe-vpcs --query 'Vpcs[].CidrBlock'
scripts/aws-local.sh iam list-roles --query 'Roles[?contains(RoleName,`devsecops`)].RoleName'
scripts/aws-local.sh s3api get-bucket-encryption --bucket devsecops-gitops-dev-app-data-000000000000
terraform -chdir=terraform output
```

Idempotence (aucun drift) :

```bash
terraform -chdir=terraform plan -var-file=localstack.tfvars -detailed-exitcode   # code 0 = "No changes"
```

Tester le **moindre privilège IAM** :

```bash
make iam-test        # 15 PASS - "Least privilege: all checks passed"
```

---

## 7. Kubernetes : plateforme, déploiement Helm, RBAC

```bash
make k8s-platform    # namespaces inventory-dev/prod (PSA restricted), quotas, RBAC
make helm-deploy     # helm upgrade --install + helm test
make rbac-test       # 24 PASS - "RBAC: all checks passed"
```

Vérifications manuelles utiles :

```bash
kubectl -n inventory-dev get deploy,pods,svc,networkpolicy,pdb
kubectl -n inventory-dev port-forward svc/inventory-api 8080:80 &
curl -s localhost:8080/version
kubectl auth can-i get secrets -n inventory-dev --as=jane --as-group=inventory-deployers   # no
```

Test de Pod Security (doit être **refusé**) :

```bash
kubectl -n inventory-dev run evil --image=nginx --privileged   # Error: violates PodSecurity "restricted:latest"
```

---

## 8. GitOps avec ArgoCD

### 8.1 Installer ArgoCD

```bash
make argocd-install
kubectl -n argocd port-forward svc/argocd-server 8443:443 &
# https://localhost:8443  - utilisateur admin, mot de passe affiché par le script
```

### 8.2 Publier le dépôt sur VOTRE compte GitHub

```bash
# créer un dépôt vide "devsecops-gitops-platform" sur votre compte, puis :
scripts/set-repo-url.sh https://github.com/<vous>/devsecops-gitops-platform.git
git add -A && git commit -m "chore: set GitOps repository URL"
git remote add origin https://github.com/<vous>/devsecops-gitops-platform.git
git push -u origin main
```

> Dépôt privé : déclarer les identifiants dans ArgoCD
> `argocd repo add https://github.com/<vous>/devsecops-gitops-platform.git --username <vous> --password <PAT lecture seule>`

### 8.3 Enregistrer les applications

```bash
make gitops-bootstrap
# ou, modèle app-of-apps :  kubectl apply -f argocd/root-app.yaml
argocd login localhost:8443 --insecure --username admin --password <mdp>
argocd app list
```

**Attendu :** `platform` et `inventory-api-dev` → `Synced / Healthy` ; `inventory-api-prod` → `OutOfSync` (sync manuelle volontaire). Synchroniser la prod après revue :

```bash
argocd app diff inventory-api-prod
argocd app sync inventory-api-prod
```

> Le registre `localhost:5001` n'est joignable que depuis votre VM. Sur un vrai cluster, utilisez ECR ou GHCR (le pipeline met à jour `image.repository` automatiquement).

### 8.4 Boucle GitOps complète en local

```bash
GITOPS_REMOTE=origin make ci-local
```

Le script exécute : tests → 7 gates Trivy → build → gate image → push → modification de `values-dev.yaml` → `git push`. ArgoCD détecte le commit (polling 3 min, ou `argocd app get inventory-api-dev --refresh`) et effectue un **rolling update sans interruption**.

Tester le **self-heal** :

```bash
kubectl -n inventory-dev set image deploy/inventory-api inventory-api=nginx:latest
argocd app get inventory-api-dev   # OutOfSync puis, quelques secondes après, Synced : la modification est annulée
```

---

## 9. Pipeline GitHub Actions

Dès le `git push` sur votre compte, `.github/workflows/ci-cd.yml` s'exécute :

- **Sans configuration** : l'image est poussée sur `ghcr.io/<vous>/inventory-api` (jeton `GITHUB_TOKEN`).
- **Avec AWS** : définir les *variables* de dépôt `AWS_ROLE_ARN` (output `iam_roles.ci_pipeline`), `ECR_REGISTRY` (`<compte>.dkr.ecr.<région>.amazonaws.com`) et `AWS_REGION`. Aucune clé secrète n'est nécessaire (OIDC).

Les rapports SARIF de Trivy apparaissent dans **Security → Code scanning**.

---

## 10. Nettoyage

```bash
make tf-destroy
helm uninstall inventory-api -n inventory-dev
make env-down
```
