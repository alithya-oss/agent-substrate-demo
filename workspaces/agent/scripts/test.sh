#!/usr/bin/env bash
# End-to-end: post an Alertmanager payload to the receiver, then check that the reasoning
# ConfigMap exists and a labelled workflow is waiting at human-approval.
# AGENT_RUNTIME=actor: the actor is suspended first, the alert goes through actor-lifecycle and
# atenet-router, and the test asserts the actor woke up (SUSPENDED -> RUNNING).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl; need curl
runtime=$(runtime)
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

# Backstage Kubernetes plugin (deploy/kubernetes/backstage-rbac.yaml): reads agent-demo, no Secrets, no writes.
can_i() {
  local want=$1 verb=$2 res=$3 got
  got="$(kubectl auth can-i "$verb" "$res" -n agent-demo --as system:serviceaccount:backstage:backstage || true)"
  [[ "$got" == "$want" ]] || { echo "FAIL: backstage/backstage $verb $res in agent-demo: got $got, want $want" >&2; exit 1; }
}
can_i yes list pods; can_i yes list deployments.apps
can_i no get secrets; can_i no patch deployments.apps

stamp="$(date -u +%s)"
payload="$(cat <<JSON
{"version":"4","status":"firing","alerts":[{"status":"firing","fingerprint":"e2e-$stamp",
 "startsAt":"2026-01-01T00:00:00Z",
 "labels":{"alertname":"ServiceMemoryLeak","severity":"critical","remediation":"restart-or-heapdump","pod":"orders-e2e"},
 "annotations":{"summary":"e2e test alert","catalog_entity":"component:default/orders"}}]}
JSON
)"

# Reach the receiver through the API server service proxy (kubectl proxy).
port="${PROXY_PORT:-18001}"
kubectl proxy --port "$port" >/dev/null 2>&1 &
proxy_pid=$!
trap 'kill "$proxy_pid" 2>/dev/null || true' EXIT
url="http://127.0.0.1:$port/api/v1/namespaces/agent-demo/services/alert-receiver:http/proxy/alert"
for _ in $(seq 1 10); do curl -sf "http://127.0.0.1:$port/healthz" >/dev/null && break; sleep 1; done

actor_state() { ate get actor "$ACTOR_NAME" -a "$ATESPACE" | awk -v n="$ACTOR_NAME" '$2 == n {print $4}'; }
if [[ "$runtime" == actor ]]; then
  ate_path
  [[ "$(actor_state)" == *SUSPENDED* ]] || ate suspend actor "$ACTOR_NAME" -a "$ATESPACE" >/dev/null
  for _ in $(seq 1 30); do [[ "$(actor_state)" == *SUSPENDED* ]] && break; sleep 1; done
  before="$(actor_state)"
  [[ "$before" == *SUSPENDED* ]] || { echo "FAIL: actor not suspended before the alert ($before)" >&2; exit 1; }
  log "actor state before the alert: $before"
fi
post_alert() { curl -sf -X POST -H 'Content-Type: application/json' -d "$payload" "$url"; }
t0="$(date +%s.%N)"
resp="$(post_alert)" || { echo "FAIL: POST /alert" >&2; exit 1; }
log "receiver answered: $resp"
if [[ "$runtime" == actor ]]; then
  after="$(actor_state)"
  [[ "$after" == *RUNNING* ]] || { echo "FAIL: actor did not wake up ($after)" >&2; exit 1; }
  log "OK: actor $before -> $after, alert answered in $(awk -v a="$t0" -v b="$(date +%s.%N)" 'BEGIN{printf "%.1f", b-a}') s"
fi
inc="$(printf '%s' "$resp" | sed -n 's/.*"\(inc-[0-9a-f]*\)".*/\1/p')"
[[ -n "$inc" ]] || { echo "FAIL: no incident id in response" >&2; exit 1; }

kubectl -n remediation get configmap "incident-$inc-reasoning" -o jsonpath='{.data.reasoning\.json}' | grep -q '"step": "action"' \
  || { echo "FAIL: reasoning ConfigMap incomplete" >&2; exit 1; }

wf=""
for _ in $(seq 1 20); do
  wf="$(kubectl -n remediation get workflow -l "app=orders,agent-substrate.io/incident=$inc" -o name | head -1)"
  [[ -n "$wf" ]] && break
  sleep 2
done
[[ -n "$wf" ]] || { echo "FAIL: no labelled workflow for $inc" >&2; exit 1; }

state=""
for _ in $(seq 1 30); do
  state="$(kubectl -n remediation get "$wf" -o jsonpath='{range .status.nodes.*}{.displayName}={.phase}{"\n"}{end}' | grep '^human-approval=' || true)"
  [[ "$state" == "human-approval=Running" ]] && break
  sleep 2
done
[[ "$state" == "human-approval=Running" ]] || { echo "FAIL: workflow not waiting at human-approval ($state)" >&2; exit 1; }
log "OK: $inc -> $wf waits at human-approval"

# Idempotency: the same alert must not create a second workflow.
post_alert >/dev/null
count="$(kubectl -n remediation get workflow -l "agent-substrate.io/incident=$inc" -o name | wc -l)"
[[ "$count" -eq 1 ]] || { echo "FAIL: duplicate workflows ($count)" >&2; exit 1; }
log "OK: duplicate alert ignored"
