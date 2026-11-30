#!/usr/bin/env bash
# Argo Workflows plus the pre-approved remediation WorkflowTemplates.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl
use_context

kubectl create namespace remediation --dry-run=client -o yaml | kubectl apply -f -
helm_install argo-workflows argo https://argoproj.github.io/argo-helm \
  argo-workflows argo "$ARGO_CHART_VERSION" "$ROOT/config/argo-workflows.values.yaml"
# 'shop' may not exist yet when the platform runs alone; the Role needs it.
kubectl create namespace shop --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -k "$ROOT/manifests/remediation"
