#!/usr/bin/env bash
# MetalLB with the kind-metallb tasks of the repository (.task/kind-metallb): the address pools
# come from the kind Docker network. Install it before monitoring, argo and backstage, which
# then get a fixed LoadBalancer address.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl; need docker
use_context
export KIND_CLUSTER_NAME="$KIND_NETWORK"
"$METALLB_SCRIPTS/check-prereqs.sh"
"$METALLB_SCRIPTS/install.sh"
"$METALLB_SCRIPTS/wait.sh"
"$METALLB_SCRIPTS/configure.sh"
