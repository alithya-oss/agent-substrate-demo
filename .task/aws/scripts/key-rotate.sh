#!/usr/bin/env bash
# Issue a new time-limited Bedrock API key and write it to ENV_FILE (mode 600, outside the repo).
# The previous key stays valid so the running Secret keeps working until it is reloaded.
# REVOKE_OLD=true deletes the other keys afterwards. DRY_RUN=true checks everything but issues nothing.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_account
user_is_ours || die "iam user $IAM_USER is missing or not tagged $TAG_KEY=$TAG_VALUE (run: task aws:up)"

mapfile -t old_ids < <(aws_admin iam list-service-specific-credentials --user-name "$IAM_USER" \
  --service-name "$SERVICE_NAME" --query 'ServiceSpecificCredentials[].ServiceSpecificCredentialId' --output text | tr '\t' '\n' | sed '/^$/d')
if [[ "${#old_ids[@]}" -ge 2 && "${REVOKE_OLD:-false}" != "true" ]]; then
  die "IAM allows 2 keys per user and ${#old_ids[@]} exist. Re-run with REVOKE_OLD=true or revoke one (task aws:status lists them)."
fi
if [[ "${DRY_RUN:-false}" == "true" ]]; then
  echo "dry run: would issue a ${KEY_DAYS}-day key and write $ENV_FILE; existing keys: ${#old_ids[@]}"
  exit 0
fi

umask 077
mkdir -p "$(dirname "$ENV_FILE")"
tmp="$(mktemp "$(dirname "$ENV_FILE")/.bedrock.env.XXXXXX")"; trap 'rm -f "$tmp"' EXIT
read -r new_id expires secret < <(aws_admin iam create-service-specific-credential --user-name "$IAM_USER" \
  --service-name "$SERVICE_NAME" --credential-age-days "$KEY_DAYS" \
  --query 'ServiceSpecificCredential.[ServiceSpecificCredentialId,ExpirationDate,ServiceCredentialSecret]' --output text)
printf 'AWS_REGION=%s\nBEDROCK_MODEL_ID=%s\nAWS_BEARER_TOKEN_BEDROCK=%s\n' \
  "$AWS_REGION" "$BEDROCK_MODEL_ID" "$secret" >"$tmp"
unset secret
chmod 600 "$tmp"; mv "$tmp" "$ENV_FILE"; trap - EXIT
echo "new key $new_id, expires $expires, written to $ENV_FILE (mode 600)"

if [[ "${REVOKE_OLD:-false}" == "true" ]]; then
  for id in "${old_ids[@]}"; do
    [[ "$id" == "$new_id" ]] && continue
    aws_admin iam delete-service-specific-credential --user-name "$IAM_USER" --service-specific-credential-id "$id"
    echo "revoked old key $id"
  done
fi
echo "reload the cluster Secret: cd agent && AGENT_MODE=llm task up"
