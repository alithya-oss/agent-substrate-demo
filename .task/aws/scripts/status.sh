#!/usr/bin/env bash
# Read-only inventory of the demo's AWS resources. Prints no secret.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_account

if ! user_exists; then
  echo "iam user $IAM_USER: absent (run: task aws:up)"
  exit 0
fi
tags="$(aws_admin iam list-user-tags --user-name "$IAM_USER" --query 'Tags[].[Key,Value]' --output text | tr '\t' '=' | paste -sd' ')"
echo "iam user $IAM_USER: present, tags: $tags"
if aws_admin iam get-user-policy --user-name "$IAM_USER" --policy-name "$POLICY_NAME" >/dev/null 2>&1; then
  echo "inline policy $POLICY_NAME: present"
else
  echo "inline policy $POLICY_NAME: absent (run: task aws:up)"
fi
echo "api keys (id, status, expires):"
aws_admin iam list-service-specific-credentials --user-name "$IAM_USER" --service-name "$SERVICE_NAME" \
  --query 'ServiceSpecificCredentials[].[ServiceSpecificCredentialId,Status,ExpirationDate]' --output text \
  | sed 's/^/  /' || true
if [[ -f "$ENV_FILE" ]]; then
  echo "local file $ENV_FILE: present, mode $(stat -c %a "$ENV_FILE")"
else
  echo "local file $ENV_FILE: absent (run: task aws:key:rotate)"
fi
