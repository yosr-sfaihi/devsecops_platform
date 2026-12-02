# FAQ et dépannage

Les entrées marquées **[rencontré]** sont des problèmes réellement survenus pendant la construction du projet, avec leur cause et leur correction.

## LocalStack

**Le conteneur LocalStack s'arrête avec `License activation failed` / exit code 55. [rencontré]**
Depuis 2026, `localstack/localstack:latest` exige `LOCALSTACK_AUTH_TOKEN`. Utilisez `localstack/localstack:4.10` (dernière Community sans jeton, valeur par défaut de `setup-local-env.sh`) ou fournissez votre jeton.

**`docker ps` affiche LocalStack `(unhealthy)` alors que l'API répond. [rencontré]**
Le healthcheck interne exécute `localstack status`, qui joint `localhost.localstack.cloud` (résolu par DNS public vers 127.0.0.1). Sans DNS externe, il échoue. Vérifiez plutôt `curl -s localhost:4566/_localstack/health`. Ce n'est pas bloquant.

**`terraform apply` échoue sur `aws_ecr_repository` ou `aws_eks_cluster`.**
ECR et EKS sont des fonctions LocalStack Pro. Laissez `enable_ecr = false` / `enable_eks = false` en Community.

**L'AWS CLI répond `InvalidClientTokenId` ou contacte le vrai AWS.**
Utilisez `scripts/aws-local.sh` (endpoint + identifiants factices) ou `aws --endpoint-url http://localhost:4566`.

**`iam simulate-principal-policy` répond `explicitDeny` alors que la politique autorise l'action. [rencontré]**
Le simulateur de LocalStack Community ne gère que des ARN exacts (aucun joker, même `*`). `scripts/iam-least-privilege-test.sh` utilise donc par défaut `scripts/iam_policy_eval.py` ; sur AWS, ajoutez `--simulator`.

## Terraform

**`Failed to query available provider packages` / registry inaccessible. [rencontré]**
Derrière un pare-feu qui bloque `registry.terraform.io`, utilisez un miroir local de providers :
```bash
V=5.100.0; D=~/.terraform.d/plugins/registry.terraform.io/hashicorp/aws; mkdir -p $D
curl -fsSLo $D/terraform-provider-aws_${V}_linux_amd64.zip \
  https://releases.hashicorp.com/terraform-provider-aws/${V}/terraform-provider-aws_${V}_linux_amd64.zip
terraform init
```

**`.terraform.lock.hcl` ne contient que le hash `linux_amd64`.**
Pour d'autres plateformes : `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`.

**`Error: Invalid value for variable github_repository`.**
Remplacez le placeholder `<your-github-user>` de `aws.tfvars` : format `owner/repo`.

## Docker / image

**`pip install` échoue pendant `docker build` (`No matching distribution`). [rencontré]**
Le conteneur de build n'atteint pas PyPI (proxy). Passez le proxy et son CA :
`docker build --network host --secret id=proxy_ca,src=/chemin/ca.crt --build-arg HTTPS_PROXY=$HTTPS_PROXY app/`
(ou `PROXY_CA=/chemin/ca.crt make ci-local`).

**Trivy signale encore des CVE OS « fixed » après `apt-get upgrade`. [rencontré]**
`apt-get update` renvoie 0 même quand les index ne se téléchargent pas : l'image n'était pas patchée, sans rien signaler. Le Dockerfile utilise désormais `apt-get update --error-on=any`. Si vos miroirs Debian sont bloqués, le build échoue explicitement ; `OS_PATCH=false` permet de continuer en connaissance de cause.

**`docker run` : le conteneur reste `starting` puis `unhealthy`.**
`docker logs inventory-api-test` ; vérifier que le port 8080 est libre et que l'image a été construite avec le bon contexte (`app/`).

## Kubernetes (kind / k3s)

**kind : `kubeadm init` échoue, `runc create failed: can't get final child's PID from pipe`. [rencontré]**
Survient dans des environnements où les conteneurs imbriqués sont restreints (bac à sable, certains conteneurs CI). Sur une VM VMware classique, kind fonctionne. Alternative utilisée ici : **k3s** directement sur l'hôte.

**k3s : pods en `ContainerCreating`, `failed to update /proc/self/oom_score_adj: Permission denied`. [rencontré]**
Environnement sans `CAP_SYS_RESOURCE`. Activer `restrict_oom_score_adj` dans containerd :
```bash
D=/var/lib/rancher/k3s/agent/etc/containerd
awk "{print} /^\[plugins.'io.containerd.cri.v1.runtime'\]\$/{print \"  restrict_oom_score_adj = true\"}" $D/config.toml > $D/config.toml.tmpl
# redémarrer k3s
```

**`kubectl logs` / `exec` : `Error from server: ... :10250 ... EOF`. [rencontré]**
L'API server passe par un proxy HTTP pour joindre le kubelet. Ajoutez l'IP du nœud et les CIDR du cluster à `NO_PROXY` avant de démarrer k3s :
`export NO_PROXY=$NO_PROXY,192.0.2.0/24,10.42.0.0/16,10.43.0.0/16`.

**`ErrImagePull` sur `localhost:5001/inventory-api`.**
kind : relancer `scripts/setup-local-env.sh` (configure `hosts.toml` et connecte le registry au réseau `kind`). k3s : `/etc/rancher/k3s/registries.yaml` doit déclarer le miroir `localhost:5001 → http://127.0.0.1:5001`.

**Pod refusé : `violates PodSecurity "restricted:latest"`.**
C'est voulu : le namespace applique PSA *restricted*. Ajoutez `runAsNonRoot`, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`.

**`helm test --logs` : `pods "...-test" not found`. [rencontré]**
La politique `hook-delete-policy: hook-succeeded` supprime le pod avant la lecture des logs ; le chart n'utilise plus que `before-hook-creation`.

**`kubectl auth can-i get pods/log` renvoie `yes` pour un viewer. [rencontré]**
`pods/log` est interprété comme « le pod nommé log ». Syntaxe correcte : `kubectl auth can-i get pods --subresource=log`.

## ArgoCD

**Pods ArgoCD en `ImagePullBackOff` (`quay.io` inaccessible). [rencontré]**
Autoriser `quay.io` (et `ghcr.io` pour Dex). En réseau très restreint, `scripts/sandbox/argocd-image/` reconstruit l'image à partir du **binaire officiel** de la release GitHub (les binaires `argocd` et `helm` doivent être copiés dans ce dossier avant le build).

**`argocd-repo-server` en CrashLoop : `gpg ... failed exit status 2` puis `gpg-wrapper.sh not found`. [rencontré]**
Propre à l'image reconstruite : installer `gnupg` + `gpg-agent` et copier les scripts amont `hack/gpg-wrapper.sh`, `hack/git-verify-wrapper.sh`, `entrypoint.sh`. L'image officielle `quay.io` n'est pas concernée.

**Application `Unknown` / `repository not found`.**
`repoURL` contient encore `YOUR_GITHUB_USER` : `scripts/set-repo-url.sh <url>`. Dépôt privé : `argocd repo add <url> --username ... --password <PAT lecture seule>`.

**`inventory-api-dev` reste `OutOfSync` : `namespace inventory-dev not found`.**
L'application `platform` crée les namespaces ; le `retry` règle l'ordre en quelques secondes. Sinon : `argocd app sync platform` puis `argocd app sync inventory-api-dev`.

**Un `kubectl scale` est annulé par ArgoCD.**
Les applications ignorent `/spec/replicas` (`ignoreDifferences` + `RespectIgnoreDifferences=true`). Si le scale est annulé, vérifiez que ces options sont bien présentes.

## GitHub Actions

**`Error: Could not assume role with OIDC`.**
La condition `sub` du rôle CI n'accepte que `repo:<owner>/<repo>:ref:refs/heads/main` : vérifier `github_repository` dans `aws.tfvars`, et que le workflow tourne sur `main` avec `id-token: write`.

**Le push GHCR échoue (`denied`).**
Paramètres du dépôt → Actions → *Workflow permissions* : lecture/écriture, ou autoriser le package pour le dépôt.

**Le job `gitops-update-dev` ne pousse pas (`protected branch`).**
Autoriser `github-actions[bot]` à pousser sur `main`, ou adapter le job pour ouvrir une PR (comme `promote-prod.yml`).
