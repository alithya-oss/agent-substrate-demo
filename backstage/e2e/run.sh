#!/usr/bin/env bash
# Screen test of the remediation card in the real app, against a fake Argo
# server (e2e/fake-argo.mjs). Needs Node 24, curl and network access.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export OUT="${OUT:-$PWD/e2e/out}"
rm -rf "$OUT" && mkdir -p "$OUT"

node e2e/fake-argo.mjs &
fake=$!
yarn backstage-cli repo start --config "$PWD/app-config.yaml" --config "$PWD/e2e/app-config.e2e.yaml" > "$OUT/start.log" 2>&1 &
app=$!
trap 'kill "$fake" "$app" 2>/dev/null || true' EXIT

for _ in $(seq 1 120); do
  if curl -fs -o /dev/null http://localhost:3000 \
     && curl -fs -o /dev/null http://localhost:7007/.backstage/health/v1/liveness; then
    break
  fi
  sleep 3
done

pw="$(mktemp -d)"
(cd "$pw" && npm init -y > /dev/null && npm install --silent playwright > /dev/null && npx playwright install --with-deps chromium > /dev/null)
cp e2e/card.mjs "$pw/"
(cd "$pw" && node card.mjs) ||
  { tail -40 "$OUT/start.log"; exit 1; }
