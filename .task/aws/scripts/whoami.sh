#!/usr/bin/env bash
# Show the AWS identity; fail when the account is not the demo account.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_account
