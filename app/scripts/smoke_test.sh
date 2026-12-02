#!/usr/bin/env bash
# Smoke test against a running instance: ./smoke_test.sh http://localhost:8080
set -euo pipefail
BASE_URL="${1:-http://localhost:8080}"
pass() { printf '  \033[32m[PASS]\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m[FAIL]\033[0m %s\n' "$1"; exit 1; }

echo "Smoke testing ${BASE_URL}"
curl -fsS "${BASE_URL}/healthz" | grep -q '"ok"' && pass "GET /healthz" || fail "GET /healthz"
curl -fsS "${BASE_URL}/readyz" | grep -q '"ready"' && pass "GET /readyz" || fail "GET /readyz"
curl -fsS "${BASE_URL}/version" | grep -q 'inventory-api' && pass "GET /version" || fail "GET /version"
ID=$(curl -fsS -X POST -H 'Content-Type: application/json' \
      -d '{"name":"smoke-item","quantity":42}' "${BASE_URL}/api/v1/items" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])') \
  && pass "POST /api/v1/items (id=${ID})" || fail "POST /api/v1/items"
curl -fsS "${BASE_URL}/api/v1/items/${ID}" | grep -q 'smoke-item' && pass "GET /api/v1/items/${ID}" || fail "GET item"
code=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "${BASE_URL}/api/v1/items/${ID}")
[ "$code" = "204" ] && pass "DELETE /api/v1/items/${ID} -> 204" || fail "DELETE item ($code)"
echo "All smoke tests passed."
