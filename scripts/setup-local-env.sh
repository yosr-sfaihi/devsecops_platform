#!/usr/bin/env bash
# Starts the local lab: LocalStack (AWS emulator) + Docker registry + kind cluster.
# Idempotent: safe to run several times.
set -euo pipefail
LOCALSTACK_IMAGE="${LOCALSTACK_IMAGE:-localstack/localstack:4.10}"   # last Community tag usable without auth token
REG_NAME=kind-registry; REG_PORT=5001; CLUSTER=devsecops
cd "$(dirname "$0")/.."

echo ">> LocalStack (${LOCALSTACK_IMAGE})"
if ! docker ps --format '{{.Names}}' | grep -qx localstack; then
  docker rm -f localstack >/dev/null 2>&1 || true
  docker run -d --name localstack -p 4566:4566 \
    ${LOCALSTACK_AUTH_TOKEN:+-e LOCALSTACK_AUTH_TOKEN=$LOCALSTACK_AUTH_TOKEN} \
    "$LOCALSTACK_IMAGE" >/dev/null
fi
until curl -sf http://localhost:4566/_localstack/health >/dev/null; do sleep 2; done
echo "   LocalStack ready: $(curl -s http://localhost:4566/_localstack/health | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["edition"],d["version"])')"

echo ">> Local registry (localhost:${REG_PORT})"
if ! docker ps --format '{{.Names}}' | grep -qx "$REG_NAME"; then
  docker rm -f "$REG_NAME" >/dev/null 2>&1 || true
  docker run -d --restart=always -p "127.0.0.1:${REG_PORT}:5000" --name "$REG_NAME" registry:2 >/dev/null
fi

echo ">> kind cluster '${CLUSTER}'"
if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  kind create cluster --config scripts/local-env/kind-config.yaml --wait 120s
fi
# Make "localhost:5001" resolve to the registry container from inside the node
# (official kind local-registry recipe).
for node in $(kind get nodes --name "$CLUSTER"); do
  docker exec "$node" mkdir -p "/etc/containerd/certs.d/localhost:${REG_PORT}"
  printf '[host."http://%s:5000"]\n' "$REG_NAME" | \
    docker exec -i "$node" cp /dev/stdin "/etc/containerd/certs.d/localhost:${REG_PORT}/hosts.toml"
done
docker network connect kind "$REG_NAME" 2>/dev/null || true
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:${REG_PORT}"
YAML
kubectl get nodes
echo ">> Lab ready."
