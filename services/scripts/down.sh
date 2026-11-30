#!/usr/bin/env bash
# Delete the kind cluster of this workspace.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kind
kind delete cluster --name "$CLUSTER_NAME"
