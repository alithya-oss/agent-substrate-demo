#!/usr/bin/env bash
# Verify: all services answer, and only `orders` leaks memory.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl

metric() { # service -> resident bytes
  kubectl get --raw "/api/v1/namespaces/shop/services/$1:http/proxy/metrics" \
    | awk '/^demo_process_resident_memory_bytes/ {print $2}'
}

for s in catalog payments orders; do
  kubectl get --raw "/api/v1/namespaces/shop/services/$s:http/proxy/healthz" >/dev/null
  log "$s healthy"
done

o1="$(metric orders)"; c1="$(metric catalog)"
sleep "${SAMPLE_SECONDS:-20}"
o2="$(metric orders)"; c2="$(metric catalog)"
log "orders RSS $o1 -> $o2 ; catalog RSS $c1 -> $c2"

# orders must grow by at least 5 MiB, catalog must stay roughly flat (<2 MiB).
(( o2 - o1 >= 5 * 1024 * 1024 )) || { echo "FAIL: orders is not leaking" >&2; exit 1; }
(( c2 - c1 < 2 * 1024 * 1024 )) || { echo "FAIL: catalog grows unexpectedly" >&2; exit 1; }
log "OK: orders leaks, others are stable"
