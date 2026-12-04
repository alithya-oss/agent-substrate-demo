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

# Degrade every payments pod: POST /fault through the API server pod proxy.
degrade_payments() {
  local pod
  for pod in $("${K[@]}" -n shop get pod -l app.kubernetes.io/name=payments -o name); do
    "${K[@]}" create --raw "/api/v1/namespaces/shop/pods/${pod#pod/}:8080/proxy/fault" -f /dev/null >/dev/null
  done
}

inject() {
  case $1 in
    load-spike)
      log "load-spike: 20 req/s on catalog"
      "${K[@]}" apply -f "$ROOT/k8s/scenarios/loadgen-catalog.yaml" ;;
    failing-dependency)
      log "failing-dependency: 5 req/s on orders, payments answers 503"
      "${K[@]}" apply -f "$ROOT/k8s/scenarios/loadgen-orders.yaml"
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
