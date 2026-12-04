#!/usr/bin/env bash
# Build the agent image, load it into kind and deploy it. Needs the platform cluster
# (Argo Workflows and its remediation RBAC: `STACK=argo task up` in workspaces/platform/ is enough).
# Optional: CATALOG_URL (+ CATALOG_TOKEN) to read the real Backstage catalog.
# Optional: AGENT_MODE=llm with BEDROCK_ENV_FILE (default ~/.config/agent-substrate-demo/bedrock.env),
# a file with AWS_REGION, BEDROCK_MODEL_ID and AWS_BEARER_TOKEN_BEDROCK, turned into Secret
# agent-demo/bedrock-credentials. The file stays outside the repository.
# Optional: AGENT_RUNTIME=deployment (default) or actor. Actor mode runs the agent as a suspended
# Agent Substrate actor woken by Alertmanager through a relay (see scripts/up-actor.sh); it needs
# CATALOG_URL and CATALOG_TOKEN.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need docker; need kind; need kubectl
runtime=$(runtime)
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

VCS_REF="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
docker build -t "$IMAGE" \
  --build-arg "VCS_REF=$VCS_REF" \
  --build-arg "BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -f "$REPO_ROOT/workspaces/agent/containers/agent/Dockerfile" "$REPO_ROOT"
load_image "$IMAGE"

kubectl apply -k "$ROOT/deploy/kubernetes"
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
mode="${AGENT_MODE:-policy}"
case "$mode" in
  policy)
    kubectl -n agent-demo delete secret bedrock-credentials --ignore-not-found >/dev/null ;;
  llm)
    env_file="${BEDROCK_ENV_FILE:-$HOME/.config/agent-substrate-demo/bedrock.env}"
    [[ -r "$env_file" ]] || { echo "AGENT_MODE=llm needs $env_file (AWS_REGION, BEDROCK_MODEL_ID, AWS_BEARER_TOKEN_BEDROCK)" >&2; exit 1; }
    for key in AWS_REGION BEDROCK_MODEL_ID AWS_BEARER_TOKEN_BEDROCK; do
      grep -q "^$key=." "$env_file" || { echo "$env_file has no $key" >&2; exit 1; }
    done
    kubectl -n agent-demo create secret generic bedrock-credentials --from-env-file="$env_file" \
      --dry-run=client -o yaml | kubectl apply -f - >/dev/null ;;
  *) echo "AGENT_MODE must be policy or llm, got $mode" >&2; exit 1 ;;
esac
kubectl -n agent-demo create configmap agent-mode --from-literal=mode="$mode" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
log "agent mode: $mode"

log "agent runtime: $runtime"
if [[ "$runtime" == actor ]]; then
  exec "$(dirname "${BASH_SOURCE[0]}")/up-actor.sh"
fi
if kubectl -n agent-demo get deployment actor-lifecycle >/dev/null 2>&1; then
  log "removing the actor mode objects"
  actor_cleanup
fi
kubectl -n agent-demo rollout restart deployment/alert-receiver >/dev/null
kubectl -n agent-demo rollout status deployment/alert-receiver --timeout=120s
