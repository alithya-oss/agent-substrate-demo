#!/usr/bin/env bash
# Argo Workflows plus the pre-approved remediation WorkflowTemplates.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl
use_context

kubectl create namespace remediation --dry-run=client -o yaml | kubectl apply -f -
extra=()
if lb_enabled; then
  ip="$(lb_ip "$ARGO_LB_OFFSET")"
  log "Argo Workflows server on LoadBalancer http://$ip:2746"
  extra+=(--set server.serviceType=LoadBalancer
    --set-string "server.serviceAnnotations.metallb\.io/loadBalancerIPs=$ip")
fi
helm_install argo-workflows argo https://argoproj.github.io/argo-helm \
  argo-workflows argo "$ARGO_CHART_VERSION" "$ROOT/deploy/kubernetes/config/argo-workflows.values.yaml" \
  "${extra[@]}"
if lb_enabled; then
  pin_node_port argo argo-workflows-server 2746 "$ARGO_NODE_PORT"
  log "Argo Workflows server NodePort $ARGO_NODE_PORT"
fi
# 'shop' may not exist yet when the platform runs alone; the Role needs it.
kubectl create namespace shop --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -k "$ROOT/deploy/kubernetes/remediation"
