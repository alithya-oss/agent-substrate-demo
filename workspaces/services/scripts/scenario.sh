#!/usr/bin/env bash
# Inject or clear the faults of the llm-vs-policy scenarios on the shop services.
#   scenario.sh <load-spike|failing-dependency|bad-rollout|all> <inject|clear>
# CLUSTER_NAME selects the kube context (kind-<name>), like the other scripts.
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl
K=(kubectl --context "kind-$CLUSTER_NAME")
usage() { echo "usage: $0 load-spike|failing-dependency|bad-rollout|all inject|clear" >&2; exit 2; }
[[ $# -eq 2 ]] || usage
SCENARIO=$1
ACTION=$2

# Degrade every payments pod: POST /fault through the API server pod proxy. `kubectl create --raw`
# sends no JSON content type (HTTP 415), so a short-lived `kubectl proxy` and curl are used.
degrade_payments() {
  local pod proxy_log port pid
  need curl
  proxy_log=$(mktemp)
  "${K[@]}" proxy --port=0 >"$proxy_log" 2>&1 &
  pid=$!
  for _ in $(seq 1 20); do grep -q 'serving on' "$proxy_log" && break; sleep 0.5; done
  port=$(sed -n 's/.*127.0.0.1:\([0-9]*\).*/\1/p' "$proxy_log" | head -1)
  for pod in $("${K[@]}" -n shop get pod -l app.kubernetes.io/name=payments -o name); do
    curl -fsS -X POST -H 'Content-Type: application/json' -o /dev/null \
      "http://127.0.0.1:$port/api/v1/namespaces/shop/pods/${pod#pod/}:8080/proxy/fault"
  done
  kill "$pid" 2>/dev/null || true
  rm -f "$proxy_log"
}
inject() {
  case $1 in
    load-spike)
      log "load-spike: 20 req/s on catalog"
      "${K[@]}" apply -f "$ROOT/deploy/kubernetes/scenarios/loadgen-catalog.yaml" ;;
    failing-dependency)
      log "failing-dependency: 5 req/s on orders, payments answers 503"
      "${K[@]}" apply -f "$ROOT/deploy/kubernetes/scenarios/loadgen-orders.yaml"
      degrade_payments ;;
    bad-rollout)
      log "bad-rollout: new catalog revision that exits after 15 s"
      "${K[@]}" -n shop set env deployment/catalog CRASH_AFTER_SECONDS=15 ;;
    *) usage ;;
  esac
}

clear_faults() {
  case $1 in
    load-spike)
      "${K[@]}" -n shop delete deployment loadgen-catalog --ignore-not-found ;;
    failing-dependency)
      "${K[@]}" -n shop delete deployment loadgen-orders --ignore-not-found
      # The degraded state lives in the process: new pods are healthy.
      "${K[@]}" -n shop delete pod -l app.kubernetes.io/name=payments --wait=false ;;
    bad-rollout)
      "${K[@]}" -n shop set env deployment/catalog CRASH_AFTER_SECONDS- ;;
    *) usage ;;
  esac
}

run() {
  local s
  if [[ $SCENARIO == all ]]; then
    for s in load-spike failing-dependency bad-rollout; do "$1" "$s"; done
  else
    "$1" "$SCENARIO"
  fi
}

case $ACTION in
  inject) run inject ;;
  clear) run clear_faults ;;
  *) usage ;;
esac
