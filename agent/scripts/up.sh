#!/usr/bin/env bash
# Build the agent image, load it into kind and deploy it. Needs the platform cluster
# (Argo Workflows and its remediation RBAC: `STACK=argo task up` in platform/ is enough).
# Optional: CATALOG_URL (+ CATALOG_TOKEN) to read the real Backstage catalog.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need docker; need kind; need kubectl
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

VCS_REF="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
docker build -t "$IMAGE" \
  --build-arg "VCS_REF=$VCS_REF" \
  --build-arg "BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  "$ROOT"
kind load docker-image "$IMAGE" --name "$CLUSTER_NAME"

kubectl apply -k "$ROOT/k8s"
# Fallback catalog: the services workspace descriptor (simulated catalog).
kubectl -n agent-demo create configmap catalog-fallback \
  --from-file=catalog-info.yaml="$CATALOG_INFO" --dry-run=client -o yaml | kubectl apply -f -
if [[ -n "${CATALOG_URL:-}" ]]; then
  kubectl -n agent-demo create configmap catalog-source --from-literal=url="$CATALOG_URL" \
    --dry-run=client -o yaml | kubectl apply -f -
  if [[ -n "${CATALOG_TOKEN:-}" ]]; then
    kubectl -n agent-demo create secret generic catalog-token --from-literal=token="$CATALOG_TOKEN" \
      --dry-run=client -o yaml | kubectl apply -f -
  fi
fi
kubectl -n agent-demo rollout restart deployment/alert-receiver >/dev/null
kubectl -n agent-demo rollout status deployment/alert-receiver --timeout=120s
