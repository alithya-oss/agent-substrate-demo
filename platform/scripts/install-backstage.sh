#!/usr/bin/env bash
# Backstage from the official Helm chart. Override the image with the custom app
# (agent card, LikeC4 TechDocs) via BACKSTAGE_IMAGE_REPOSITORY / BACKSTAGE_IMAGE_TAG.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl
use_context

extra=()
[[ -n "${BACKSTAGE_IMAGE_REPOSITORY:-}" ]] && extra+=(--set "backstage.image.repository=$BACKSTAGE_IMAGE_REPOSITORY")
[[ -n "${BACKSTAGE_IMAGE_TAG:-}" ]] && extra+=(--set "backstage.image.tag=$BACKSTAGE_IMAGE_TAG")

helm_install backstage backstage https://backstage.github.io/charts \
  backstage backstage "$BACKSTAGE_CHART_VERSION" "$ROOT/config/backstage.values.yaml" "${extra[@]}"
