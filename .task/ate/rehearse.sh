#!/usr/bin/env bash
# Rehearsal of the demo on kind: alert -> agent -> suspended workflow -> approval -> restart.
#
#   task ate:up     (.task/ate/rehearse.sh up)     build the whole stack (platform, services, agent)
#   task ate:run    (.task/ate/rehearse.sh run)    play the scenario, with timings
#   task ate:reset  (.task/ate/rehearse.sh reset)  back to a clean state between two runs
#   task ate:scenario -- <name>  (.task/ate/rehearse.sh scenario <name>)  inject one llm-vs-policy fault and
#                   show what the agent chose: load-spike | failing-dependency | bad-rollout. Silences the orders
#                   leak alert, waits for the real alert (several minutes), applies DECISION (default here: cancel),
#                   then clears the fault. Set AGENT_MODE=llm at "up" to see the model choose; policy shows the table
#   task ate:down   (.task/ate/rehearse.sh down)   delete the cluster
#
# Environment:
#   CLUSTER_NAME   kind cluster name (default: agent-substrate-demo)
#   STACK          platform components (default: "substrate metallb monitoring argo backstage")
#   ALERT          real | synthetic. real waits for the Prometheus alert (about 3 min after
#                  the leak starts), synthetic posts an Alertmanager payload (default: real)
#   DECISION       approve | cancel (default: approve)
#   AGENT_MODE     policy | llm (Amazon Bedrock, see workspaces/agent/README.md), read by "up" (default: policy)
#   AGENT_RUNTIME  deployment | actor. actor runs the agent as a suspended Agent Substrate actor (sandbox
#                  class gvisor) woken by the alert through actor-lifecycle and atenet-router; "up" applies the
#                  router allowlist and the credential grant of workspaces/agent/README.md, "run" suspends the
#                  actor first and prints its state before and after the alert. "up" defaults to deployment;
#                  "run" and "reset" detect the runtime on the cluster when it is not set. A crashed actor
#                  (worker lost, e.g. after a host reboot) is reverted to its last snapshot
#   APPROVE_VIA    card | api. card clicks the button of the Backstage card in headless
#                  Chromium (Playwright container) and saves screenshots to OUT;
#                  api calls the Argo API like the card backend does (default: card)
#   WAIT_FOR_LEAK  true | false. With ALERT=synthetic, first wait until the orders pod shows a
#                  memory trend in Prometheus (2 min of samples, working set >= LEAK_MIN_MIB, default
#                  80), so the llm mode decides on a real leak (default: false)
#   KEY_DAYS       validity of the Bedrock key in days, used for the expiry warning of "up" in llm mode (default: 7)
#   KEY_WARN_HOURS warn when the key expires in less than this many hours (default: 48)
#   OUT            screenshot directory (default: .task/ate/out)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
STACK="${STACK:-substrate metallb monitoring argo backstage}"
ALERT="${ALERT:-real}"
DECISION_SET="${DECISION:-}"
DECISION="${DECISION:-approve}"
APPROVE_VIA="${APPROVE_VIA:-card}"
WAIT_FOR_LEAK="${WAIT_FOR_LEAK:-false}"
LEAK_MIN_MIB="${LEAK_MIN_MIB:-80}"
OUT="${OUT:-$HERE/out}"
PLAYWRIGHT_IMAGE="${PLAYWRIGHT_IMAGE:-mcr.microsoft.com/playwright:v1.65.1-noble}"
AGENT_RUNTIME_SET="${AGENT_RUNTIME:+yes}"
AGENT_RUNTIME="${AGENT_RUNTIME:-deployment}"
export CLUSTER_NAME STACK AGENT_RUNTIME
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

# Warn (never fail) when the Bedrock API key of the llm mode is close to its expiry. The key file is
# written by `task aws:key:rotate` with a KEY_DAYS-day key, so its age gives the expiry without an AWS call.
warn_key_expiry() {
  [[ "${AGENT_MODE:-policy}" == "llm" ]] || return 0
  local file="${BEDROCK_ENV_FILE:-$HOME/.config/agent-substrate-demo/bedrock.env}"
  local days="${KEY_DAYS:-7}" warn_hours="${KEY_WARN_HOURS:-48}" mtime left
  if [[ ! -f "$file" ]]; then
    say "WARNING: $file not found, the llm mode has no Bedrock key (task aws:key:rotate)"
    return 0
  fi
  mtime="$(stat -c %Y "$file" 2>/dev/null || stat -f %m "$file" 2>/dev/null || echo "")"
  [[ "$mtime" =~ ^[0-9]+$ ]] || return 0
  left=$(( (mtime + days * 86400 - $(date +%s)) / 3600 ))
  if (( left < 0 )); then
    say "WARNING: the Bedrock key expired about $(( -left )) h ago. Run: task aws:key:rotate, then reload the agent Secret"
  elif (( left < warn_hours )); then
    say "WARNING: the Bedrock key expires in about $left h (limit ${warn_hours} h). Run: task aws:key:rotate, then reload the agent Secret"
  fi
}

RELAY_SPIFFE_ID=spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle
# Actor mode: the credential grant of workspaces/agent/deploy/kubernetes/actor-grants. Applied only over the
# install default (no grant) or an identical policy, so other grants are never overwritten.
grant_actor_credentials() {
  local policy
  policy="$("${K[@]}" -n ate-system get cm k8s-credential-provider-namespace-policy -o jsonpath='{.data.namespace-policy\.yaml}')"
  if grep -q 'atespace: agent-demo' <<<"$policy"; then
    say "credential grant for atespace agent-demo already present"
    return
  fi
  grep -qx 'policies: \[\]' <<<"$policy" || {
    echo "ate-system/k8s-credential-provider-namespace-policy holds other grants: add {atespace: agent-demo, allowedNamespaces: [agent-demo]} by hand, then restart deployment/k8s-credential-provider" >&2
    exit 1
  }
  say "grant atespace agent-demo the Secrets of namespace agent-demo"
  "${K[@]}" apply -f "$ROOT/workspaces/agent/deploy/kubernetes/actor-grants/namespace-policy.yaml" >/dev/null
  "${K[@]}" -n ate-system rollout restart deployment/k8s-credential-provider >/dev/null
  "${K[@]}" -n ate-system rollout status deployment/k8s-credential-provider --timeout=120s
}
cmd_up() {
  warn_key_expiry
  if [[ "$AGENT_RUNTIME" == "actor" ]]; then
    # Router allowlist: the relay may call atenet-router. Read by install-substrate.sh.
    case ",${SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS:-}," in
      *",$RELAY_SPIFFE_ID,"*) ;;
      *) SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS="${SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS:+$SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS,}$RELAY_SPIFFE_ID" ;;
    esac
    export SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS
  fi
  # Services deploy to the platform cluster: skip their own cluster creation.
  CLUSTER_NAME="$CLUSTER_NAME" STACK="$STACK" "$ROOT/workspaces/platform/scripts/up.sh"
  [[ "$AGENT_RUNTIME" != "actor" ]] || grant_actor_credentials
  CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/workspaces/services/scripts/up.sh"
  "${K[@]}" apply -k "$ROOT/workspaces/services/deploy/kubernetes/monitoring"
  # The agent reads the real catalog with the static token generated by install-backstage.sh.
  local catalog_token=""
  if [[ " $STACK " == *" backstage "* ]]; then
    catalog_token="$("${K[@]}" -n backstage get secret backstage-demo-tokens -o jsonpath='{.data.AGENT_CATALOG_TOKEN}' | base64 -d)"
  fi
  if [[ -n "$catalog_token" ]]; then
    CLUSTER_NAME="$CLUSTER_NAME" CATALOG_URL="http://backstage.backstage.svc.cluster.local:7007" \
      CATALOG_TOKEN="$catalog_token" "$ROOT/workspaces/agent/scripts/up.sh"
  else
    CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/workspaces/agent/scripts/up.sh"
  fi
}

# Actor mode helpers: kubectl-ate comes from `go install` of the substrate checkout.
ate() { PATH="$PATH:$(go env GOPATH 2>/dev/null || echo "$HOME/go")/bin" kubectl-ate --context "kind-$CLUSTER_NAME" "$@" 2> >(grep -v '^Warning: no --token-file' >&2); }
actor_state() { ate get actor alert-receiver -a agent-demo | awk '$2 == "alert-receiver" {print $4}'; }
actor_suspended() { [[ "$(actor_state)" == *SUSPENDED* ]]; }
# A crashed actor (its worker died, for example when the host rebooted) cannot be suspended or
# resumed: revert it to its last snapshot, which leaves it suspended. It keeps no state between alerts.
suspend_actor() {
  if [[ "$(actor_state)" == *CRASHED* ]]; then
    say "agent actor crashed, reverting it to its last snapshot"
    ate revert actor alert-receiver -a agent-demo >/dev/null
  fi
  actor_suspended || ate suspend actor alert-receiver -a agent-demo >/dev/null
  wait_for "the actor to be suspended" 60 actor_suspended
}
# run and reset: without AGENT_RUNTIME, use the runtime that "up" installed. Actor mode is the one
# with Deployment actor-lifecycle in agent-demo.
detect_runtime() {
  [[ -z "$AGENT_RUNTIME_SET" ]] || return 0
  if "${K[@]}" -n agent-demo get deployment actor-lifecycle >/dev/null 2>&1; then
    AGENT_RUNTIME=actor
  fi
  say "agent runtime: $AGENT_RUNTIME (detected on the cluster)"
}
# Click the card button in headless Chromium, through a port-forward to Backstage.
decide_with_card() {
  local port=17007
  mkdir -p "$OUT"
  chmod a+rwx "$OUT"
  "${K[@]}" -n backstage port-forward svc/backstage "$port:7007" >/dev/null 2>&1 &
  cleanup_pids+=("$!")
  wait_for "Backstage port-forward" 60 curl -sf "http://127.0.0.1:$port/.backstage/health/v1/readiness"
  # --userns=host: --network host is refused on Docker daemons with userns-remap.
  docker run --rm --userns=host --network host --ipc host \
    -v "$HERE/card.mjs:/work/card.mjs:ro" -v "$OUT:/out" \
    -e BASE_URL="http://127.0.0.1:$port" -e OUT=/out -e DECISION="$DECISION" \
    -w /work "$PLAYWRIGHT_IMAGE" \
    bash -c 'npm init -y >/dev/null && npm install --silent --no-audit --no-fund playwright@1.65.1 >/dev/null && node card.mjs'
}

# Same calls as the card backend, with the backstage token.
decide_with_api() {
  local wf=$1 token port=12746 action=resume
  [[ "$DECISION" == "cancel" ]] && action=stop
  token="$("${K[@]}" -n remediation get secret backstage-token -o jsonpath='{.data.token}' | base64 -d)"
  "${K[@]}" -n argo port-forward svc/argo-workflows-server "$port:2746" >/dev/null 2>&1 &
  cleanup_pids+=("$!")
  sleep 3
  curl -sf -X PUT -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    -d '{"namespace":"remediation","nodeFieldSelector":"displayName=human-approval"}' \
    "http://127.0.0.1:$port/api/v1/workflows/remediation/${wf#*/}/$action" >/dev/null \
    || die "Argo $action failed"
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

reasoning_has_action() {
  "${K[@]}" -n remediation get configmap "incident-$1-reasoning" -o jsonpath='{.data.reasoning\.json}' \
    | grep -q '"step": "action"'
}

# Prometheus instant query through the API server proxy; prints the first value, or nothing.
prom_value() {
  local q
  q="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1")"
  "${K[@]}" get --raw "/api/v1/namespaces/monitoring/services/kps-prometheus:http-web/proxy/api/v1/query?query=$q" \
    | python3 -c '
import json, sys
r = json.load(sys.stdin)["data"]["result"]
print(r[0]["value"][1] if r else "")'
}

# True when the orders pod has 2 min of memory samples and a working set >= LEAK_MIN_MIB.
leak_visible() {
  local pod sel now before
  pod="$(orders_pod)"
  sel="namespace=\"shop\",pod=\"$pod\",container=\"app\""
  now="$(prom_value "max(container_memory_working_set_bytes{$sel}) / 2^20")"
  before="$(prom_value "max(container_memory_working_set_bytes{$sel} offset 2m) / 2^20")"
  [[ -n "$now" && -n "$before" ]] || return 1
  python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)' "$now" "$LEAK_MIN_MIB"
}

# Approval level of a workflow: the value of its "approval" parameter, empty when it has none.
workflow_approval() {
  "${K[@]}" -n remediation get "$1" \
    -o jsonpath='{.spec.arguments.parameters[?(@.name=="approval")].value}'
}

print_reasoning() {
  echo "--- agent reasoning ---"
  "${K[@]}" -n remediation get configmap "incident-$1-reasoning" -o jsonpath='{.data.reasoning\.json}' \
    | python3 -c '
import json, sys
for step in json.load(sys.stdin):
    print("  [%s] %s" % (step["step"], step["text"]))'
  echo "-----------------------"
}

workflow_finished() {
  [[ "$("${K[@]}" -n remediation get "$1" -o jsonpath='{.status.phase}')" =~ ^(Succeeded|Failed|Error)$ ]]
}

# True when the newest agent workflow differs from the one given (empty: any workflow).
new_workflow() {
  local latest
  latest="$(latest_workflow)"
  [[ -n "$latest" && "$latest" != "$1" ]]
}

latest_workflow() {
  "${K[@]}" -n remediation get workflow -l 'agent-substrate.io/managed-by=agent' \
    --sort-by=.metadata.creationTimestamp -o name | tail -1 | grep .
}

approval_running() {
  "${K[@]}" -n remediation get "$1" -o jsonpath='{range .status.nodes.*}{.displayName}={.phase}{"\n"}{end}' \
    | grep -qx 'human-approval=Running'
}

cmd_run() {
  local before_pod wf inc phase template baseline_wf
  detect_runtime
  before_pod="$(orders_pod)"
  # Workflows that existed before this run must not be mistaken for the new one.
  baseline_wf="$(latest_workflow || true)"
  say "orders pod before: $before_pod"
  if [[ "$AGENT_RUNTIME" == "actor" ]]; then
    suspend_actor
    say "agent actor before the alert: $(actor_state)"
  fi

  if [[ "$ALERT" == "synthetic" && "$WAIT_FOR_LEAK" == "true" ]]; then
    say "waiting for a memory trend on orders (2 min of samples, >= $LEAK_MIN_MIB MiB)"
    wait_for "the orders memory trend" 600 leak_visible
    before_pod="$(orders_pod)"
    say "trend visible on $before_pod"
  fi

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

  wait_for "the agent workflow" 120 new_workflow "$baseline_wf"
  wf="$(latest_workflow)"
  inc="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.metadata.labels.agent-substrate\.io/incident}')"
  # The agent writes the action step right after submitting the workflow.
  wait_for "the reasoning action step" 60 reasoning_has_action "$inc"
  [[ "$AGENT_RUNTIME" != "actor" ]] || say "agent actor after the alert: $(actor_state)"
  template="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.spec.workflowTemplateRef.name}')"

  if [[ "$(workflow_approval "$wf")" != "required" ]]; then
    # Read-only decision (e.g. collect-diagnostics): nothing for a human to approve.
    say "agent submitted $wf ($template) for incident $inc: no human approval needed"
    print_reasoning "$inc"
    wait_for "workflow end" 180 workflow_finished "$wf"
    phase="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.status.phase}')"
    say "workflow phase: $phase; nothing to approve, orders left running ($(orders_pod))"
    [[ "$phase" == "Succeeded" ]] || die "read-only workflow did not succeed"
    say "OK (read-only decision)"
    return 0
  fi

  wait_for "human-approval to wait" 120 approval_running "$wf"
  say "agent submitted $wf ($template) for incident $inc, suspended at human-approval"
  print_reasoning "$inc"

  say "human decision: $DECISION via $APPROVE_VIA"
  if [[ "$APPROVE_VIA" == "card" ]]; then
    decide_with_card || die "card decision failed (screenshots in $OUT)"
  else
    decide_with_api "$wf"
  fi

  wait_for "workflow end" 180 workflow_finished "$wf"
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

# One llm-vs-policy scenario (workspaces/services/scripts/scenario.sh): inject the fault, wait for the
# alert and the agent workflow, print the template and the reasoning, apply the decision, clear the fault.
# The orders leak would also alert: it is silenced (30 min) and its pod replaced, which keeps the same
# ReplicaSet (a rollout restart would not). DECISION defaults to cancel here, nothing is changed on the cluster.
# Create an Alertmanager silence (JSON on stdin) through a short-lived `kubectl proxy`.
# `kubectl create --raw` sends no JSON content type (HTTP 415).
post_silence() {
  local proxy_log port pid rc=0
  proxy_log=$(mktemp)
  "${K[@]}" proxy --port=0 >"$proxy_log" 2>&1 &
  pid=$!
  for _ in $(seq 1 20); do grep -q 'serving on' "$proxy_log" && break; sleep 0.5; done
  port=$(sed -n 's/.*127.0.0.1:\([0-9]*\).*/\1/p' "$proxy_log" | head -1)
  curl -fsS -X POST -H 'Content-Type: application/json' -o /dev/null --data-binary @- \
    "http://127.0.0.1:$port/api/v1/namespaces/monitoring/services/kps-alertmanager:http-web/proxy/api/v2/silences" || rc=$?
  kill "$pid" 2>/dev/null || true
  rm -f "$proxy_log"
  return "$rc"
}
cmd_scenario() {
  local name=${1:-} baseline_wf wf inc template target ends
  case "$name" in
    load-spike | failing-dependency | bad-rollout) ;;
    *) die "usage: $0 scenario load-spike|failing-dependency|bad-rollout" ;;
  esac
  "${K[@]}" get ns remediation >/dev/null 2>&1 || die "cluster kind-$CLUSTER_NAME not reachable (CLUSTER_NAME=$CLUSTER_NAME)"
  DECISION="${DECISION_SET:-cancel}"
  detect_runtime
  [[ "$AGENT_RUNTIME" != "actor" ]] || suspend_actor
  ends="$(python3 -c 'import datetime as d; print((d.datetime.now(d.timezone.utc) + d.timedelta(minutes=30)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
  say "silencing ServiceMemoryLeak on orders for 30 min, replacing the orders pod"
  python3 -c '
import datetime as d, json, sys
now = d.datetime.now(d.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
print(json.dumps({"matchers": [
    {"name": "alertname", "value": "ServiceMemoryLeak", "isRegex": False},
    {"name": "pod", "value": "orders-.*", "isRegex": True}],
  "startsAt": now, "endsAt": sys.argv[1], "createdBy": "rehearse.sh", "comment": "scenario " + sys.argv[2]}))' \
    "$ends" "$name" \
    | post_silence
  "${K[@]}" -n shop delete pod "$(orders_pod)" --wait=false >/dev/null
  baseline_wf="$(latest_workflow || true)"
  say "injecting $name"
  "$ROOT/workspaces/services/scripts/scenario.sh" "$name" inject
  say "waiting for the alert and the agent workflow (several minutes)"
  wait_for "the agent workflow" 900 new_workflow "$baseline_wf"
  wf="$(latest_workflow)"
  inc="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.metadata.labels.agent-substrate\.io/incident}')"
  wait_for "the reasoning action step" 60 reasoning_has_action "$inc"
  template="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.spec.workflowTemplateRef.name}')"
  target="$("${K[@]}" -n remediation get "$wf" -o jsonpath='{.spec.arguments.parameters[?(@.name=="deployment")].value}')"
  say "agent submitted $wf: template $template on deployment $target (incident $inc)"
  print_reasoning "$inc"
  if approval_running "$wf" 2>/dev/null || wait_for "human-approval to wait" 60 approval_running "$wf"; then
    say "human decision: $DECISION via $APPROVE_VIA"
    if [[ "$APPROVE_VIA" == "card" ]]; then
      decide_with_card || say "card decision failed (screenshots in $OUT)"
    else
      decide_with_api "$wf"
    fi
    wait_for "workflow end" 180 workflow_finished "$wf"
    say "workflow phase: $("${K[@]}" -n remediation get "$wf" -o jsonpath='{.status.phase}')"
  fi
  say "clearing the fault"
  "$ROOT/workspaces/services/scripts/scenario.sh" "$name" clear
  say "OK: scenario $name played. task ate:reset restores the agent state"
}
# Back to a clean state between two runs, on the existing cluster (nothing is rebuilt):
#   - clears the scenario faults (scenario.sh all clear),
#   - deletes the agent workflows (suspended or not) of namespace remediation,
#   - deletes the incident reasoning ConfigMaps, so the Backstage card starts empty,
#   - restarts the orders deployment: new pod, leak counter back to 0, restart counter back to 0,
#     so ServiceMemoryLeak fires again about 2 to 3.5 min later.
# Only objects labelled agent-substrate.io/managed-by=agent or agent-substrate.io/incident are removed.
# The WorkflowTemplates, RBAC, agent, Alertmanager and Prometheus are left alone.
# DRY_RUN=true lists what would be deleted. RESET_ORDERS=false keeps the current orders pod.
cmd_reset() {
  local dry="${DRY_RUN:-false}"
  "${K[@]}" get ns remediation >/dev/null 2>&1 || die "cluster kind-$CLUSTER_NAME not reachable (CLUSTER_NAME=$CLUSTER_NAME)"
  say "cluster kind-$CLUSTER_NAME"
  detect_runtime
  if [[ "$dry" == "true" ]]; then
    say "DRY RUN, nothing deleted. Would delete:"
    "${K[@]}" -n remediation get workflow -l 'agent-substrate.io/managed-by=agent' -o name
    "${K[@]}" -n remediation get configmap -l 'agent-substrate.io/incident' -o name
    [[ "${RESET_ORDERS:-true}" == "true" ]] && echo "rollout restart deployment/orders (namespace shop)"
    return 0
  fi
  say "clearing scenario faults"
  CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/workspaces/services/scripts/scenario.sh" all clear
  say "deleting agent workflows"
  "${K[@]}" -n remediation delete workflow -l 'agent-substrate.io/managed-by=agent' --wait=false
  say "deleting incident reasoning ConfigMaps"
  "${K[@]}" -n remediation delete configmap -l 'agent-substrate.io/incident'
  if [[ "${RESET_ORDERS:-true}" == "true" ]]; then
    say "restarting orders (new pod, leak counter back to 0)"
    "${K[@]}" -n shop rollout restart deployment/orders
    "${K[@]}" -n shop rollout status deployment/orders --timeout=120s
    say "orders pod: $(orders_pod). ServiceMemoryLeak fires in about 2 to 3.5 min."
  fi
  if [[ "$AGENT_RUNTIME" == "actor" ]]; then
    suspend_actor
    say "agent actor left suspended"
  fi
  say "OK: clean state. Next: task ate:run (or ALERT=synthetic task ate:run)"
}

cmd_down() { CLUSTER_NAME="$CLUSTER_NAME" "$ROOT/workspaces/platform/scripts/down.sh"; }

case "${1:-}" in
  up) cmd_up ;;
  run) cmd_run ;;
  reset) cmd_reset ;;
  scenario) cmd_scenario "${2:-}" ;;
  down) cmd_down ;;
  *) echo "usage: $0 up|run|reset|scenario <name>|down" >&2; exit 2 ;;
esac
