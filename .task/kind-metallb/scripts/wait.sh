#!/usr/bin/env bash
# Wait for the MetalLB controller and speaker pods to become Ready.
set -euo pipefail

kubectl wait --namespace metallb-system \
  --for=condition=ready pod \
  --selector=app=metallb \
  --timeout=120s
