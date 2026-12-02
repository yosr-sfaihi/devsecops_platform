# sandbox/ - only for egress-restricted environments

These files were needed only because the build sandbox blocked `quay.io`.
On a normal VM, **do not use them**: `scripts/install-argocd.sh` pulls the official images.

`argocd-image/Dockerfile` re-packages the **official** `argocd` v2.14.11 release binary
(GitHub release) exactly like upstream's image (same symlinks, user 999, gnupg, upstream
`gpg-wrapper.sh`, `git-verify-wrapper.sh`, `entrypoint.sh`). Copy the `argocd` and `helm`
binaries into this folder before `docker build` (they are git-ignored).
