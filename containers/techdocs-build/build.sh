#!/usr/bin/env bash
# Build the TechDocs site of this repository in the techdocs-build image and check that
# every LikeC4 view of the Markdown became a custom element, with its JS bundle, and
# that the full LikeC4 viewer is published with its placeholder on the Architecture page.
# Usage: containers/techdocs-build/build.sh [output-dir]   (default: ./site)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IMAGE="${IMAGE:-techdocs-build:local}"
OUT="${1:-$ROOT/site}"
PROJECT="${LIKEC4_PROJECT:-agent-substrate-demo}"

mkdir -p "$OUT"
# With a remapped container UID (rootless Docker) the mounted directory must be writable by all.
chmod a+rwx "$OUT"
docker build -t "$IMAGE" \
  --build-arg "VCS_REF=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)" \
  --build-arg "BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -f "$ROOT/containers/techdocs-build/Dockerfile" "$ROOT"

# The generator rewrites mkdocs.yml when it removes plugins, so work on a copy.
# --defaultPlugin keeps the likec4 plugin that is not on the TechDocs allow-list, and
# --dangerouslyAllowAdditionalKeys hooks keeps the hook that builds the LikeC4 viewer.
docker run --rm \
  -v "$ROOT:/src:ro" -v "$(cd "$OUT" && pwd):/out" \
  -u "$(id -u):$(id -g)" -e HOME=/tmp \
  --entrypoint sh "$IMAGE" -c \
  'mkdir /tmp/work && cp -r /src/. /tmp/work/ \
   && techdocs-cli generate --no-docker --source-dir /tmp/work --output-dir /out --defaultPlugin likec4 \
        --dangerouslyAllowAdditionalKeys hooks'

bundle="$OUT/assets/mkdocs_likec4/likec4_views_${PROJECT}.js"
[[ -s "$bundle" ]] || { echo "FAIL: missing LikeC4 bundle $bundle" >&2; exit 1; }

expected="$(grep -rh '^```likec4-view' "$ROOT/docs" | wc -l)"
actual="$( (grep -rho "<${PROJECT}-view" "$OUT" --include=index.html || true) | wc -l)"
echo "likec4 views: expected $expected, rendered as custom elements $actual"
[[ "$expected" -gt 0 && "$expected" -eq "$actual" ]] || { echo "FAIL: view count mismatch" >&2; exit 1; }

viewer="$OUT/architecture/viewer/index.html"
[[ -s "$viewer" ]] || { echo "FAIL: missing LikeC4 viewer $viewer" >&2; exit 1; }
grep -o 'src="\./assets/[^"]*"' "$viewer" | cut -d'"' -f2 | while read -r asset; do
  [[ -s "$OUT/architecture/viewer/$asset" ]] || { echo "FAIL: missing viewer asset $asset" >&2; exit 1; }
done
grep -q 'data-likec4-viewer="architecture/viewer/index.html"' "$OUT/architecture/index.html" \
  || { echo "FAIL: no viewer placeholder on the Architecture page" >&2; exit 1; }
echo "likec4 viewer: published in architecture/viewer/"
