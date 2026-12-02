# syntax=docker/dockerfile:1.7
# ---------- Stage 1: build wheels / virtualenv ----------
FROM python:3.13-slim-trixie AS builder

ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
# Optional corporate-proxy CA passed as a BuildKit secret (never stored in a layer):
#   docker build --secret id=proxy_ca,src=/path/ca.crt --build-arg HTTPS_PROXY=... app/
RUN --mount=type=secret,id=proxy_ca \
    if [ -s /run/secrets/proxy_ca ]; then export PIP_CERT=/run/secrets/proxy_ca; fi \
    && pip install --upgrade pip \
    && pip install -r requirements.txt \
    && pip uninstall -y pip   # no package manager left in the shipped venv

# ---------- Stage 2: minimal runtime ----------
FROM python:3.13-slim-trixie AS runtime

ARG IMAGE_TAG=dev
LABEL org.opencontainers.image.title="inventory-api" \
      org.opencontainers.image.description="Demo REST API - DevSecOps GitOps platform" \
      org.opencontainers.image.licenses="MIT"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    PYTHONPATH=/app/src \
    IMAGE_TAG=${IMAGE_TAG}

# Patch OS packages (fail hard if the index can't be fetched), drop pip/setuptools
# from the base image (fewer CVEs), create a dedicated non-root user.
# OS_PATCH=false only for egress-restricted sandboxes where Debian mirrors are blocked.
ARG OS_PATCH=true
RUN --mount=type=secret,id=proxy_ca \
    if [ "$OS_PATCH" = "true" ]; then \
    sed -i 's|http://deb.debian.org|https://deb.debian.org|g' /etc/apt/sources.list.d/debian.sources \
    && if [ -s /run/secrets/proxy_ca ]; then \
         echo 'Acquire::https::CAInfo "/run/secrets/proxy_ca";' > /etc/apt/apt.conf.d/99proxy-ca; fi \
    && apt-get update --error-on=any \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* /etc/apt/apt.conf.d/99proxy-ca; \
    else echo "WARNING: OS packages NOT patched (OS_PATCH=false)"; fi \
    && (python -m pip uninstall -y pip setuptools wheel || true) \
    && groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY --chown=10001:10001 src/ ./src/

USER 10001:10001
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
    CMD ["python", "-m", "inventory_api.healthcheck"]

ENTRYPOINT ["uvicorn", "inventory_api.main:app", "--host", "0.0.0.0", "--port", "8080"]
CMD ["--no-access-log"]
