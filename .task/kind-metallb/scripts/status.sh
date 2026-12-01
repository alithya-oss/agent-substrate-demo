#!/usr/bin/env bash
# Show the MetalLB pods, address pools and LoadBalancer services. Read only.
set -euo pipefail

kubectl get pods -n metallb-system
kubectl get ipaddresspools,l2advertisements -n metallb-system
kubectl get svc -A --field-selector spec.type=LoadBalancer
