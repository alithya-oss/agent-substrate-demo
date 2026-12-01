#!/usr/bin/env bash
# Deploy a sample nginx LoadBalancer service and check it answers from WSL2.
set -euo pipefail

kubectl create deployment lb-test --image=nginx:alpine --dry-run=client -o yaml | kubectl apply -f -
kubectl expose deployment lb-test --port=80 --type=LoadBalancer --dry-run=client -o yaml | kubectl apply -f -
kubectl rollout status deployment/lb-test --timeout=120s

echo "Waiting for EXTERNAL-IP assignment..."
for _ in $(seq 1 30); do
  ext_ip="$(kubectl get svc lb-test -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
  if [[ -n "$ext_ip" ]]; then
    echo "Assigned EXTERNAL-IP: $ext_ip"
    echo "Testing HTTP connectivity from WSL2..."
    # MetalLB announces the address a few seconds after assigning it.
    curl -sI --max-time 5 --retry 10 --retry-delay 2 --retry-all-errors "http://${ext_ip}" | head -n 5
    exit 0
  fi
  sleep 2
done
echo "Timed out waiting for EXTERNAL-IP." >&2
exit 1
