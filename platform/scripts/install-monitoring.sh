#!/usr/bin/env bash
# kube-prometheus-stack: Prometheus, Alertmanager, Grafana, cAdvisor and kube-state-metrics.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl
use_context

helm_install kube-prometheus-stack prometheus-community https://prometheus-community.github.io/helm-charts \
  kube-prometheus-stack monitoring "$KPS_CHART_VERSION" "$ROOT/config/kube-prometheus-stack.values.yaml"
