# LocalStack ou AWS réel

## 1. Ce qui change, ce qui ne change pas

Le **même code Terraform** sert aux deux cibles. Seul le fichier de variables change.

| Aspect | LocalStack (`localstack.tfvars`) | AWS réel (`aws.tfvars`) |
|---|---|---|
| `use_localstack` | `true` | `false` |
| Endpoints du provider | `http://localhost:4566` pour chaque service | valeurs AWS par défaut (`null`) |
| Identifiants | factices (`test`/`test`), uniquement en mode LocalStack | profil AWS, SSO (`aws sso login`) ou OIDC |
| Validations du provider | `skip_credentials_validation`, `skip_requesting_account_id`, `s3_use_path_style` | désactivées (comportement normal) |
| Compte | `000000000000` | votre compte |
| ECR | `enable_ecr = false` (fonction Pro) → registry `registry:2` sur `localhost:5001` | `enable_ecr = true` |
| EKS | `enable_eks = false` (fonction Pro) → cluster kind (ou k3s) | `enable_eks = true` |
| NAT Gateway | `false` | `true` (payant) |
| État Terraform | local (`terraform.tfstate`, ignoré par Git) | S3 + verrou DynamoDB (`backend.tf.example`) |
| Coût | 0 € | VPC/NAT/EKS/nœuds facturés : **détruire après la démo** |

Services LocalStack Community réellement utilisés : EC2 (VPC, subnets, routes, SG, flow logs), IAM, STS, KMS, S3, DynamoDB, CloudWatch Logs.

## 2. Basculer vers un vrai compte AWS

### Étape 1 : identifiants (jamais dans le dépôt)

```bash
aws configure sso          # recommandé
aws sso login --profile platform-admin
export AWS_PROFILE=platform-admin
aws sts get-caller-identity
```

### Étape 2 : variables

```bash
cd terraform
cp aws.tfvars.example aws.tfvars          # aws.tfvars est ignoré par Git
# éditer : github_repository = "<vous>/devsecops-gitops-platform", région...
```

### Étape 3 : déployer (état local d'abord)

```bash
terraform init
terraform plan  -var-file=aws.tfvars -out=tfplan
terraform apply tfplan
```

### Étape 4 : migrer l'état vers S3 (recommandé)

```bash
cp backend.tf.example backend.tf          # renseigner bucket = output tf_state_backend.bucket
terraform init -migrate-state
```

### Étape 5 : brancher la CI et le cluster

```bash
terraform output iam_roles                  # ci_pipeline -> variable GitHub AWS_ROLE_ARN
terraform output ecr_repository_url         # -> variable GitHub ECR_REGISTRY (partie avant le '/')
aws eks update-kubeconfig --name devsecops-gitops-dev --role-arn <k8s_deployer>   # via VPN/bastion (endpoint privé)
```

Puis, dans le cluster EKS : `scripts/install-argocd.sh`, `scripts/set-repo-url.sh`, `make gitops-bootstrap`. Dans `values-*.yaml`, remplacez `image.repository` par l'URL ECR et l'ARN du rôle IRSA par celui de votre compte.

### Étape 6 : tester le moindre privilège sur AWS

```bash
scripts/iam-least-privilege-test.sh --simulator aws
```

### Étape 7 : détruire

```bash
terraform destroy -var-file=aws.tfvars
```

## 3. Points d'attention en réel

- L'endpoint EKS est **privé** : accès via VPN, bastion ou SSM. L'ouvrir (`eks_public_access_cidrs`) est signalé CRITICAL par Trivy.
- Le rôle deployer exige le **MFA** (`aws:MultiFactorAuthPresent`).
- Les empreintes OIDC (`thumbprint_list`) sont conservées pour compatibilité ; AWS valide désormais les fournisseurs GitHub et EKS via sa propre chaîne de confiance.
- Sans `enable_nat_gateway`, les nœuds EKS en subnets privés n'ont pas d'accès sortant (ajouter NAT ou des VPC endpoints ECR/S3/STS).
