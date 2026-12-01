#!/usr/bin/env bash
# Minimal Converse call with the API key alone (no IAM credentials), to prove key and model work.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need aws
[[ -f "$ENV_FILE" ]] || die "$ENV_FILE not found (run: task aws:key:rotate)"
mode="$(stat -c %a "$ENV_FILE")"
[[ "$mode" == "600" ]] || die "$ENV_FILE has mode $mode, expected 600"
set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a
unset AWS_PROFILE
reply="$(aws bedrock-runtime converse --region "$AWS_REGION" --model-id "$BEDROCK_MODEL_ID" \
  --messages '[{"role":"user","content":[{"text":"Reply with OK"}]}]' \
  --inference-config maxTokens=10 --query 'output.message.content[0].text' --output text)"
echo "converse $BEDROCK_MODEL_ID in $AWS_REGION: $reply"
