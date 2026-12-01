#!/usr/bin/env bash
# Print the first two octets of the kind Docker subnet (e.g. 172.20), the prefix of both pools.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kind_prefix
