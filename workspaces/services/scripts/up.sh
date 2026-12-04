#!/usr/bin/env bash
# Create (or reuse) a kind cluster, build the image and deploy the 3 services.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker; need kind; need kubectl

if ! kind get clusters | grep -qx "$CLUSTER_NAME"; then
  log "creating kind cluster $CLUSTER_NAME"
  kind create cluster --name "$CLUSTER_NAME" --config "$ROOT/kind-config.yaml"
fi
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

log "building $IMAGE"
VCS_REF="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
docker build -t "$IMAGE" \
  --build-arg "VCS_REF=$VCS_REF" \
  --build-arg "BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -f "$REPO_ROOT/workspaces/services/containers/demo-service/Dockerfile" "$REPO_ROOT"
load_image "$IMAGE"

log "deploying services"
kubectl apply -k "$ROOT/deploy/kubernetes/base"
for d in catalog payments orders; do
  kubectl -n shop rollout status "deployment/$d" --timeout=120s
done
