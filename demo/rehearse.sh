#!/usr/bin/env bash
# Rehearsal of the demo on kind: alert -> agent -> suspended workflow -> approval -> restart.
#
#   demo/rehearse.sh up        build the whole stack (platform, services, agent)
#   demo/rehearse.sh run       play the scenario, with timings
#   demo/rehearse.sh down      delete the cluster
#
# Environment:
#   CLUSTER_NAME   kind cluster name (default: agent-substrate-demo)
#   STACK          platform components (default: "substrate monitoring argo backstage")
#   ALERT          real | synthetic. real waits for the Prometheus alert (about 3 min after
#                  the leak starts), synthetic posts an Alertmanager payload (default: real)
#   DECISION       approve | cancel (default: approve)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
STACK="${STACK:-substrate monitoring argo backstage}"
ALERT="${ALERT:-real}"
DECISION="${DECISION:-approve}"
export CLUSTER_NAME STACK
K=(kubectl --context "kind-$CLUSTER_NAME")
START="$(date +%s)"
cleanup_pids=()

say() { printf '[%3ss] %s\n' "$(( $(date +%s) - START ))" "$*"; }
die() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
cleanup() { for p in "${cleanup_pids[@]}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT

wait_for() { # <description> <timeout seconds> <command...>
  local what=$1 timeout=$2 i
  shift 2
  for ((i = 0; i < timeout; i += 3)); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 3
  done
  die "timeout waiting for $what"
}

cmd_up() {
  # Services deploy to the platform cluster: skip their own cluster creation.
  CLUSTER_NAME="$CLUSTER_NAME" STACK="$STACK" "$ROOT/platform/scripts/up.sh"
  CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/services/scripts/up.sh"
  "${K[@]}" apply -k "$ROOT/services/k8s/monitoring"
  CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/agent/scripts/up.sh"
}

alert_firing() {
  "${K[@]}" get --raw '/api/v1/namespaces/monitoring/services/kps-prometheus:http-web/proxy/api/v1/alerts' \
    | python3 -c '
import json, sys
alerts = json.load(sys.stdin)["data"]["alerts"]
sys.exit(0 if any(a["labels"]["alertname"] == "ServiceMemoryLeak" and a["state"] == "firing" for a in alerts) else 1)'
}

# Name of the orders pod that is not being deleted.
orders_pod() {
  "${K[@]}" -n shop get pod -l app.kubernetes.io/name=orders \
    -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.deletionTimestamp}{"\n"}{end}' \
    | awk 'NF == 1 {print $1; exit}'
}

latest_workflow() {
  "${K[@]}" -n remediation get workflow -l 'agent-substrate.io/managed-by=agent' \
    --sort-by=.metadata.creationTimestamp -o name | tail -1
}

approval_running() {
  "${K[@]}" -n remediation get "$1" -o jsonpath='{range .status.nodes.*}{.displayName}={.phase}{"\n"}{end}' \
    | grep -qx 'human-approval=Running'
}

cmd_run() {
  local before_pod wf inc token pf_pid port=12746 phase
  before_pod="$(orders_pod)"
  say "orders pod before: $before_pod"

  if [[ "$ALERT" == "synthetic" ]]; then
    say "posting a synthetic ServiceMemoryLeak alert to the receiver"
    "${K[@]}" proxy --port 18001 >/dev/null 2>&1 &
    cleanup_pids+=("$!")
    sleep 2
    curl -sf -X POST -H 'Content-Type: application/json' \
      -d "{\"alerts\":[{\"status\":\"firing\",\"fingerprint\":\"rehearsal-$START\",\"startsAt\":\"2026-01-01T00:00:00Z\",\"labels\":{\"alertname\":\"ServiceMemoryLeak\",\"severity\":\"critical\",\"remediation\":\"restart-or-heapdump\",\"pod\":\"$before_pod\"},\"annotations\":{\"summary\":\"synthetic\",\"catalog_entity\":\"component:default/orders\"}}]}" \
      http://127.0.0.1:18001/api/v1/namespaces/agent-demo/services/alert-receiver:http/proxy/alert >/dev/null
  else
    say "waiting for the real ServiceMemoryLeak alert (orders leaks 512 KiB/s)"
    wait_for "ServiceMemoryLeak firing" 600 alert_firing
    say "alert firing in Prometheus, Alertmanager is notifying the receiver"
  fi

  wait_for "the agent workflow" 120 latest_workflow
  wf="$(latest_workflow)"
  wait_for "human-approval to wait" 120 approval_running "$wf"
  inc="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.metadata.labels.agent-substrate\.io/incident}')"
  say "agent submitted $wf for incident $inc, suspended at human-approval"
  echo "--- agent reasoning ---"
  "${K[@]}" -n remediation get configmap "incident-$inc-reasoning" -o jsonpath='{.data.reasoning\.json}' \
    | python3 -c '
import json, sys
for step in json.load(sys.stdin):
    print("  [%s] %s" % (step["step"], step["text"]))'
  echo "-----------------------"

  # The Backstage card does the same calls with the same identity.
  token="$("${K[@]}" -n remediation get secret backstage-token -o jsonpath='{.data.token}' | base64 -d)"
  "${K[@]}" -n argo port-forward svc/argo-workflows-server "$port:2746" >/dev/null 2>&1 &
  pf_pid=$!
  cleanup_pids+=("$pf_pid")
  sleep 3
  local action=resume
  [[ "$DECISION" == "cancel" ]] && action=stop
  say "human decision: $DECISION (Argo API $action with the backstage token)"
  curl -sf -X PUT -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    -d '{"namespace":"remediation","nodeFieldSelector":"displayName=human-approval"}' \
    "http://127.0.0.1:$port/api/v1/workflows/remediation/${wf#*/}/$action" >/dev/null \
    || die "Argo $action failed"

  wait_for "workflow end" 180 bash -c "[[ \"\$(${K[*]} -n remediation get $wf -o jsonpath='{.status.phase}')\" =~ ^(Succeeded|Failed|Error)\$ ]]"
  phase="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.status.phase}')"
  say "workflow phase: $phase"

  if [[ "$DECISION" == "approve" ]]; then
    [[ "$phase" == "Succeeded" ]] || die "workflow did not succeed"
    local after_pod
    after_pod="$(orders_pod)"
    [[ "$after_pod" != "$before_pod" ]] || die "orders pod was not replaced"
    say "orders restarted: $before_pod -> $after_pod"
  else
    [[ "$phase" == "Failed" ]] || die "cancel should stop the workflow"
    say "workflow stopped, orders left untouched"
  fi
  say "OK"
}

cmd_down() { CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/platform/scripts/down.sh"; }

case "${1:-}" in
  up) cmd_up ;;
  run) cmd_run ;;
  down) cmd_down ;;
  *) echo "usage: $0 up|run|down" >&2; exit 2 ;;
esac
