# Only needed when quay.io is unreachable (restricted egress, as in the build sandbox).
# Re-packages (with upstream helper scripts gpg-wrapper.sh, git-verify-wrapper.sh, entrypoint.sh)
# Re-packages the OFFICIAL argocd v2.14.11 release binary like upstream's Dockerfile does.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      git git-lfs tini gnupg gpg-agent tzdata openssh-client ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -g 999 argocd && useradd -r -u 999 -g argocd -m -d /home/argocd argocd \
    && mkdir -p /home/argocd/.ssh /app/config/ssh /app/config/tls /app/config/gpg/source /app/config/gpg/keys \
    && chown -R argocd:0 /home/argocd /app/config && chmod -R g=u /home/argocd
COPY --chmod=755 argocd helm gpg-wrapper.sh git-verify-wrapper.sh entrypoint.sh /usr/local/bin/
RUN cd /usr/local/bin && for b in argocd-server argocd-repo-server argocd-cmp-server \
      argocd-application-controller argocd-dex argocd-notifications \
      argocd-applicationset-controller argocd-k8s-auth argocd-commit-server; do ln -s argocd $b; done
ENV USER=argocd
USER 999
WORKDIR /home/argocd
