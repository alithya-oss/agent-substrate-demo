#!/usr/bin/env bash
# kube-prometheus-stack: Prometheus, Alertmanager, Grafana, cAdvisor and kube-state-metrics.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl
use_context

extra=()
if lb_enabled; then
  ip="$(lb_ip "$PROMETHEUS_LB_OFFSET")"
  log "Prometheus on LoadBalancer http://$ip:9090"
  extra+=(--set prometheus.service.type=LoadBalancer
    --set-string "prometheus.service.annotations.metallb\.io/loadBalancerIPs=$ip")
fi
helm_install kube-prometheus-stack prometheus-community https://prometheus-community.github.io/helm-charts \
  kube-prometheus-stack monitoring "$KPS_CHART_VERSION" "$ROOT/deploy/kubernetes/config/kube-prometheus-stack.values.yaml" \
  "${extra[@]}"
if lb_enabled; then
  pin_node_port monitoring kps-prometheus 9090 "$PROMETHEUS_NODE_PORT"
  log "Prometheus NodePort $PROMETHEUS_NODE_PORT"
fi
