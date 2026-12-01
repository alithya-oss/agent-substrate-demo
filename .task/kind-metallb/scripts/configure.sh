#!/usr/bin/env bash
# Detect the kind Docker subnet and apply the IPAddressPool and L2Advertisement.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kind_subnet="$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{"\n"}}{{end}}' "$KIND_CLUSTER_NAME" \
  | grep -E '^[0-9]+\.' | head -n 1 || true)"
[[ -n "$kind_subnet" ]] || die "Could not detect IPv4 subnet for Docker network '$KIND_CLUSTER_NAME'."

prefix="$(echo "$kind_subnet" | cut -d'.' -f1,2)"
pool_range="${prefix}.${IP_POOL_START_OFFSET}-${prefix}.${IP_POOL_END_OFFSET}"
echo "Detected kind subnet: $kind_subnet"
echo "Configuring MetalLB IPAddressPool: $pool_range"

kubectl apply -f - <<EOF
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: kind-pool
  namespace: metallb-system
spec:
  addresses:
  - ${pool_range}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: kind-l2
  namespace: metallb-system
spec:
  ipAddressPools:
  - kind-pool
EOF
