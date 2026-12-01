#!/usr/bin/env bash
# Verify the required CLI tools and the kind Docker network.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

for cmd in kubectl docker kind; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' is not installed or not in PATH."
done
docker network inspect "$KIND_CLUSTER_NAME" >/dev/null 2>&1 \
  || die "Docker network '$KIND_CLUSTER_NAME' not found. Ensure your kind cluster is running."
