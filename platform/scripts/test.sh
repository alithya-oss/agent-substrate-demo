#!/usr/bin/env bash
# Smoke tests per component. TESTS="monitoring argo" restricts the set.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl
use_context

TESTS="${TESTS:-substrate monitoring argo backstage}"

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
  kubectl -n remediation get workflowtemplate rolling-restart collect-diagnostics >/dev/null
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

test_backstage() {
  kubectl -n backstage wait --for=condition=Available deploy --all --timeout=300s
}

for t in $TESTS; do
  log "testing $t"
  "test_$t"
done
log "OK"
