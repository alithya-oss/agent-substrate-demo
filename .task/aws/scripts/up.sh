#!/usr/bin/env bash
# Create or update the IAM user and its inline policy. Idempotent. Does not issue a key.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_account

if user_exists; then
  user_is_ours || die "iam user $IAM_USER exists without tag $TAG_KEY=$TAG_VALUE; not touching it"
  echo "iam user $IAM_USER: exists"
else
  aws_admin iam create-user --user-name "$IAM_USER" \
    --tags "Key=$TAG_KEY,Value=$TAG_VALUE" "Key=managed-by,Value=task-aws" >/dev/null
  echo "iam user $IAM_USER: created"
fi
aws_admin iam tag-user --user-name "$IAM_USER" \
  --tags "Key=$TAG_KEY,Value=$TAG_VALUE" "Key=managed-by,Value=task-aws"
doc="$(mktemp)"; trap 'rm -f "$doc"' EXIT
policy_document >"$doc"
aws_admin iam put-user-policy --user-name "$IAM_USER" --policy-name "$POLICY_NAME" \
  --policy-document "file://$doc"
echo "inline policy $POLICY_NAME: applied (model $BEDROCK_MODEL_ID)"
first_key="$(aws_admin iam list-service-specific-credentials --user-name "$IAM_USER" \
  --service-name "$SERVICE_NAME" --query 'ServiceSpecificCredentials[0].ServiceSpecificCredentialId' --output text)"
if [[ "$first_key" == "None" ]]; then
  echo "no api key yet: run task aws:key:rotate"
fi
