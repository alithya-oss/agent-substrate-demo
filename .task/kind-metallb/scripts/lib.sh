#!/usr/bin/env bash
# Shared settings and helpers for the MetalLB tasks. Sourced, never executed.
METALLB_VERSION="${METALLB_VERSION:-v0.16.2}"
# Name of the kind Docker network (kind always creates "kind").
KIND_CLUSTER_NAME="${KIND_CLUSTER_NAME:-kind}"
# Offset for the IP range within the detected /16 or /24 Docker subnet.
IP_POOL_START_OFFSET="${IP_POOL_START_OFFSET:-255.200}"
IP_POOL_END_OFFSET="${IP_POOL_END_OFFSET:-255.250}"
export METALLB_MANIFEST="https://raw.githubusercontent.com/metallb/metallb/${METALLB_VERSION}/config/manifests/metallb-native.yaml"

die() { echo "Error: $*" >&2; exit 1; }
