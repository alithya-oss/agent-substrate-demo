#!/usr/bin/env bash
# Remove the sample nginx LoadBalancer service and deployment.
set -euo pipefail

kubectl delete svc lb-test --ignore-not-found
kubectl delete deployment lb-test --ignore-not-found
