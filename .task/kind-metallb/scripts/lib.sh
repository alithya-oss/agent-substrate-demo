#!/usr/bin/env bash
# Shared settings and helpers for the MetalLB tasks. Sourced, never executed.
METALLB_VERSION="${METALLB_VERSION:-v0.16.2}"
# Name of the kind Docker network (kind always creates "kind").
KIND_CLUSTER_NAME="${KIND_CLUSTER_NAME:-kind}"
# Offsets within the detected /16 or /24 Docker subnet.
# kind-pool: automatic assignment (test-lb and any other LoadBalancer service).
IP_POOL_START_OFFSET="${IP_POOL_START_OFFSET:-255.210}"
IP_POOL_END_OFFSET="${IP_POOL_END_OFFSET:-255.250}"
# kind-fixed: never assigned automatically. Services ask for an address in it with the
# annotation metallb.io/loadBalancerIPs (the platform pins Prometheus, Argo and Backstage).
FIXED_POOL_START_OFFSET="${FIXED_POOL_START_OFFSET:-255.200}"
FIXED_POOL_END_OFFSET="${FIXED_POOL_END_OFFSET:-255.209}"
export METALLB_MANIFEST="https://raw.githubusercontent.com/metallb/metallb/${METALLB_VERSION}/config/manifests/metallb-native.yaml"

die() { echo "Error: $*" >&2; exit 1; }

# First two octets of the IPv4 subnet of the kind Docker network, e.g. 172.20.
kind_prefix() {
  local subnet
  subnet="$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{"\n"}}{{end}}' "$KIND_CLUSTER_NAME" \
    | grep -E '^[0-9]+\.' | head -n 1 || true)"
  [[ -n "$subnet" ]] || die "Could not detect IPv4 subnet for Docker network '$KIND_CLUSTER_NAME'."
  echo "$subnet" | cut -d'.' -f1,2
}
