#!/usr/bin/env bash
# Detect the kind Docker subnet and apply the IPAddressPools and the L2Advertisement.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

prefix="$(kind_prefix)"
pool_range="${prefix}.${IP_POOL_START_OFFSET}-${prefix}.${IP_POOL_END_OFFSET}"
fixed_range="${prefix}.${FIXED_POOL_START_OFFSET}-${prefix}.${FIXED_POOL_END_OFFSET}"
echo "Detected kind subnet prefix: $prefix"
echo "Configuring MetalLB IPAddressPool kind-pool (automatic): $pool_range"
echo "Configuring MetalLB IPAddressPool kind-fixed (on request): $fixed_range"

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
kind: IPAddressPool
metadata:
  name: kind-fixed
  namespace: metallb-system
spec:
  autoAssign: false
  addresses:
  - ${fixed_range}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: kind-l2
  namespace: metallb-system
spec:
  ipAddressPools:
  - kind-pool
  - kind-fixed
EOF
