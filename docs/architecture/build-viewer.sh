#!/bin/sh
# Builds the full LikeC4 viewer (static app of `likec4 build`) of the model in
# docs/architecture/c4 into <output-dir>. Relative base and hash history, so it
# works from any sub-path, as an asset of the TechDocs site or of a deck.
# Usage: build-viewer.sh <output-dir>   (needs the likec4 CLI, Node 24)
set -eu

OUT="${1:?usage: build-viewer.sh <output-dir>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
LIKEC4="${LIKEC4:-likec4}"

rm -rf "$OUT"
# shellcheck disable=SC2086 # LIKEC4 may be a command with arguments (npx likec4).
$LIKEC4 build --base ./ --use-hash-history --no-build-webcomponent --no-use-dot \
  --title 'Self-healing platform demo' -o "$OUT" "$HERE/c4"
[ -s "$OUT/index.html" ] || { echo "FAIL: LikeC4 viewer not generated in $OUT" >&2; exit 1; }
