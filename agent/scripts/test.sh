#!/usr/bin/env bash
# End-to-end: post an Alertmanager payload to the receiver, then check that the reasoning
# ConfigMap exists and a labelled workflow is waiting at human-approval.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl; need curl
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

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

post_alert() { curl -sf -X POST -H 'Content-Type: application/json' -d "$payload" "$url"; }
resp="$(post_alert)" || { echo "FAIL: POST /alert" >&2; exit 1; }
log "receiver answered: $resp"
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
