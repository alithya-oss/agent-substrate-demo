#!/usr/bin/env bash
# Shared settings for the services workspace.
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-shop-demo}"
IMAGE="${IMAGE:-demo-service:dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT CLUSTER_NAME IMAGE

log() { printf '==> %s\n' "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || { printf 'missing tool: %s\n' "$1" >&2; exit 1; }; }
