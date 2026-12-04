#!/usr/bin/env bash
# Create the kind cluster with Agent Substrate (its quickstart), then the rest of the stack.
# Use STACK="substrate metallb monitoring argo backstage" to install a subset.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

STACK="${STACK:-substrate metallb monitoring argo backstage}"
need docker; need kubectl; need helm

if [[ " $STACK " != *" substrate "* ]]; then
  # Substrate brings its own kind cluster; without it, create a plain one.
  need kind
  if ! kind get clusters | grep -qx "$CLUSTER_NAME"; then
    kind create cluster --name "$CLUSTER_NAME" --config "$ROOT/deploy/kubernetes/config/kind.yaml"
  fi
fi

for component in $STACK; do
  log "installing $component"
  "$ROOT/scripts/install-$component.sh"
done
log "platform ready: run 'task test'"
