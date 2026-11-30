#!/usr/bin/env bash
# Shared settings for the agent workspace.
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
IMAGE="${IMAGE:-alert-receiver-agent:dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CATALOG_INFO="${CATALOG_INFO:-$ROOT/../services/catalog-info.yaml}"
export ROOT CLUSTER_NAME IMAGE CATALOG_INFO

log() { printf '==> %s\n' "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || { printf 'missing tool: %s\n' "$1" >&2; exit 1; }; }
