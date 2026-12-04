#!/usr/bin/env bash
# Actor mode of up.sh (AGENT_RUNTIME=actor): run the agent as an Agent Substrate actor (sandbox
# class gvisor), suspended until Alertmanager wakes it through actor-lifecycle and atenet-router.
# Called by up.sh after the image is built and the shared objects (namespace, ServiceAccount,
# Secrets, ConfigMaps) are applied. Prerequisites that need an admin decision are checked, not applied
# (AGENT_RUNTIME=actor task ate:up applies them):
#   - router allowlist: SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS=spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle
#   - credential grant: atespace agent-demo may read Secrets of namespace agent-demo
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need docker; need kubectl; need sed
ate_path
K=(kubectl --context "kind-$CLUSTER_NAME")
mode="${AGENT_MODE:-policy}"
relay_id=spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle
[[ -n "${CATALOG_URL:-}" && -n "${CATALOG_TOKEN:-}" ]] \
  || { echo "actor mode needs CATALOG_URL and CATALOG_TOKEN (the actor has no catalog file)" >&2; exit 1; }
"${K[@]}" -n ate-system get deploy atenet-router -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -q "$relay_id" \
  || { echo "router does not allow $relay_id. Fix: SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS=$relay_id SUBSTRATE_SANDBOX_CLASSES=gvisor workspaces/platform/scripts/install-substrate.sh" >&2; exit 1; }
"${K[@]}" -n ate-system get cm k8s-credential-provider-namespace-policy -o jsonpath='{.data.namespace-policy\.yaml}' \
  | grep -q 'atespace: agent-demo' \
  || { echo "atespace agent-demo may not read Secrets: apply workspaces/agent/deploy/kubernetes/actor-grants/namespace-policy.yaml, then kubectl -n ate-system rollout restart deployment/k8s-credential-provider" >&2; exit 1; }
render=(sed)
if [[ "$mode" == llm ]]; then
  env_file="${BEDROCK_ENV_FILE:-$HOME/.config/agent-substrate-demo/bedrock.env}"
  # Only the two non-secret keys are read, by name. The token line is never read here.
  region="$(sed -n 's/^AWS_REGION=//p' "$env_file" | head -1)"
  model="$(sed -n 's/^BEDROCK_MODEL_ID=//p' "$env_file" | head -1)"
  render+=(-e "s|@AWS_REGION@|$region|g" -e "s|@BEDROCK_MODEL_ID@|$model|g")
else
  render+=(-e '/# llm-only$/d')
fi
render+=(-e "s|@AGENT_MODE@|$mode|g")

log "push the image to $REGISTRY"
docker tag "$IMAGE" "$REGISTRY/$IMAGE"
docker push -q "$REGISTRY/$IMAGE" >/dev/null
digest="$(docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$REGISTRY/$IMAGE" | grep "^$REGISTRY/" | head -1)"
[[ -n "$digest" ]] || { echo "no registry digest for $REGISTRY/$IMAGE" >&2; exit 1; }

# actor-lifecycle and actor-kube-apiserver-proxy are plain Deployments: their images go to the kind nodes.
VCS_REF="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
for component in actor-lifecycle:actor-lifecycle actor-kube-apiserver-proxy:actor-kube-apiserver-proxy; do
  workspace="${component%%:*}" image="${component#*:}:dev"
  log "build $image (workspaces/$workspace)"
  docker build -q -t "$image" --build-arg "VCS_REF=$VCS_REF" \
    --build-arg "BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    -f "$REPO_ROOT/workspaces/$workspace/containers/$workspace/Dockerfile" "$REPO_ROOT" >/dev/null
  load_image "$image"
done
log "apply relay, API server proxy and worker pool"
"${K[@]}" apply -k "$ROOT/deploy/kubernetes/actor" >/dev/null
legacy_cleanup
"${K[@]}" -n agent-demo delete deployment/alert-receiver --ignore-not-found >/dev/null
worker_image="$("${K[@]}" get workerpool -A -o jsonpath='{.items[?(@.spec.sandboxClasses[0].name=="gvisor")].spec.workerImage}' | awk '{print $1}')"
[[ -n "$worker_image" ]] || { echo "no gvisor WorkerPool found to copy the worker image from" >&2; exit 1; }
sed "s|@WORKER_IMAGE@|$worker_image|" "$ROOT/deploy/kubernetes/actor/workerpool.yaml.tmpl" | "${K[@]}" apply -f - >/dev/null
for _ in $(seq 1 60); do
  [[ "$("${K[@]}" -n agent-actors get workerpool agent -o jsonpath='{.status.readyReplicas}')" == 1 ]] && break
  sleep 3
done
[[ "$("${K[@]}" -n agent-actors get workerpool agent -o jsonpath='{.status.readyReplicas}')" == 1 ]] \
  || { echo "worker pool agent is not ready" >&2; exit 1; }
# Same :dev tag after a rebuild: restart so that the pods run the new image.
"${K[@]}" -n agent-demo rollout restart deployment/actor-lifecycle deployment/actor-kube-apiserver-proxy >/dev/null
"${K[@]}" -n agent-demo rollout status deployment/actor-lifecycle deployment/actor-kube-apiserver-proxy --timeout=120s

log "create atespace, template and actor (gvisor)"
ate create atespace "$ATESPACE" >/dev/null 2>&1 || true
ate delete actor "$ACTOR_NAME" -a "$ATESPACE" >/dev/null 2>&1 || true
ate delete actor-template "$ACTOR_NAME" -a "$ATESPACE" >/dev/null 2>&1 || true
"${render[@]}" -e "s|@IMAGE_DIGEST@|$digest|g" "$ROOT/deploy/kubernetes/actor/actor-template.yaml.tmpl" \
  | ate create actor-template -f - >/dev/null
for _ in $(seq 1 60); do
  out="$(ate get actor-template "$ACTOR_NAME" -a "$ATESPACE" -o json)"
  grep -q '"goldenTag"' <<<"$out" && break
  grep -q '"error"' <<<"$out" && { echo "golden snapshot failed: $out" >&2; exit 1; }
  sleep 3
done
grep -q '"goldenTag"' <<<"$out" || { echo "golden snapshot not ready" >&2; exit 1; }
ate create actor "$ACTOR_NAME" -a "$ATESPACE" --template "$ACTOR_NAME" >/dev/null
"${render[@]}" "$ROOT/deploy/kubernetes/actor/egress-policy.yaml.tmpl" | ate create egress-policy "$ACTOR_NAME" -a "$ATESPACE" -f - >/dev/null
# Idle suspend: the relay calls SuspendActor on the API. The API admits connections only from
# namespaces labelled ate.dev/api-access=true, and the relay needs the role editor on the atespace.
log "let actor-lifecycle suspend the actor (namespace label, access policy editor)"
"${K[@]}" label namespace agent-demo ate.dev/api-access=true --overwrite >/dev/null
# `get access-policy` exits 0 when there is none, so look at what it returns.
policy="$(ate get access-policy -a "$ATESPACE" -o yaml 2>&1 || true)"
if grep -q "has no access policy" <<<"$policy"; then
  ate create access-policy -a "$ATESPACE" -f "$ROOT/deploy/kubernetes/actor/access-policy.yaml" >/dev/null
elif ! grep -q "$relay_id" <<<"$policy"; then
  echo "atespace $ATESPACE has an access policy without $relay_id: add it as editor (see deploy/kubernetes/actor/access-policy.yaml)" >&2
  exit 1
fi
log "actor $ATESPACE/$ACTOR_NAME ready (suspended until the first alert)"
ate get actor "$ACTOR_NAME" -a "$ATESPACE"
