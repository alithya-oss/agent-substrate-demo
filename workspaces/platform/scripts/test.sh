#!/usr/bin/env bash
# Smoke tests per component. TESTS="monitoring argo" restricts the set.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl
use_context

TESTS="${TESTS:-substrate monitoring argo rbac backstage}"

test_substrate() {
  kubectl -n ate-system get deploy -o name | grep -q .
  kubectl -n ate-system wait --for=condition=Available deploy --all --timeout=120s
}

test_monitoring() {
  kubectl -n monitoring wait --for=condition=Available deploy --all --timeout=120s
  kubectl get prometheusrule -A >/dev/null
}

test_argo() {
  kubectl -n argo wait --for=condition=Available deploy --all --timeout=120s
  kubectl -n remediation get workflowtemplate rolling-restart collect-diagnostics diagnose-and-restart scale-out rollout-undo >/dev/null
  # Dry run: a restart of a missing deployment must fail cleanly, proving RBAC and image work.
  local name
  name="$(kubectl -n remediation create -o name -f - <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: Workflow
metadata:
  generateName: smoke-
spec:
  workflowTemplateRef: {name: collect-diagnostics}
  arguments:
    parameters:
      - {name: namespace, value: shop}
      - {name: deployment, value: smoke-nonexistent}
YAML
)"
  local phase="" i
  for ((i = 0; i < 60; i++)); do
    phase="$(kubectl -n remediation get "$name" -o jsonpath='{.status.phase}')"
    [[ "$phase" == "Succeeded" || "$phase" == "Failed" || "$phase" == "Error" ]] && break
    sleep 3
  done
  [[ "$phase" == "Succeeded" ]] || { echo "FAIL: smoke workflow phase=$phase" >&2; exit 1; }
}

# can_i <yes|no> <sa as namespace:name> <verb> <resource> <namespace>
can_i() {
  local want=$1 sa=$2 verb=$3 res=$4 ns=$5 got
  got="$(kubectl auth can-i "$verb" "$res" -n "$ns" --as "system:serviceaccount:$sa" || true)"
  [[ "$got" == "$want" ]] || { echo "FAIL: $sa $verb $res in $ns: got $got, want $want" >&2; exit 1; }
}

# Backstage token: read, resume/stop (update/patch) in `remediation`, nothing else.
test_rbac() {
  can_i yes remediation:backstage get workflows.argoproj.io remediation
  can_i yes remediation:backstage patch workflows.argoproj.io remediation
  can_i yes remediation:backstage get configmaps remediation
  can_i no remediation:backstage create workflows.argoproj.io remediation
  can_i no remediation:backstage delete workflows.argoproj.io remediation
  can_i no remediation:backstage update configmaps remediation
  can_i no remediation:backstage get secrets remediation
  can_i no remediation:backstage get workflows.argoproj.io shop
  can_i no remediation:backstage patch deployments.apps shop
  # The agent submits workflows and writes reasoning, but cannot touch `shop`.
  can_i yes agent-demo:agent create workflows.argoproj.io remediation
  can_i yes agent-demo:agent create configmaps remediation
  can_i no agent-demo:agent patch deployments.apps shop
}

test_backstage() {
  kubectl -n backstage wait --for=condition=Available deploy --all --timeout=300s
  # The pod identity (Kubernetes plugin) reads `shop`, nothing else, and writes nothing.
  can_i yes backstage:backstage list pods shop
  can_i yes backstage:backstage list deployments.apps shop
  can_i no backstage:backstage get secrets shop
  can_i no backstage:backstage patch deployments.apps shop
  can_i no backstage:backstage list pods remediation
  # The agent token reads the catalog (orders is there with its selector), and nothing else.
  local token code body
  body="$(mktemp)"
  token="$(kubectl -n backstage get secret backstage-demo-tokens -o jsonpath='{.data.AGENT_CATALOG_TOKEN}' | base64 -d)"
  kubectl port-forward -n backstage svc/backstage 17008:7007 >/dev/null 2>&1 &
  local pf=$!
  sleep 3
  code="$(curl -s -o "$body" -w '%{http_code}' -H "Authorization: Bearer $token" \
    http://127.0.0.1:17008/api/catalog/entities/by-name/component/default/orders)"
  kill "$pf" 2>/dev/null || true
  [[ "$code" == "200" ]] || { echo "FAIL: catalog with agent token: HTTP $code" >&2; exit 1; }
  grep -q 'argoworkflows.argoproj.io/workflow-selector' "$body" \
    || { echo "FAIL: orders entity has no workflow-selector" >&2; exit 1; }
  rm -f "$body"
}

for t in $TESTS; do
  log "testing $t"
  "test_$t"
done
log "OK"
