#!/usr/bin/env bash
# Delete the demo's IAM user, its keys and inline policy, and the local key file.
# Only acts on an IAM user tagged project=agent-substrate-demo. The Taskfile asks for confirmation first.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_account

if ! user_exists; then
  echo "iam user $IAM_USER: already absent"
else
  user_is_ours || die "iam user $IAM_USER is not tagged $TAG_KEY=$TAG_VALUE; refusing to delete it"
  for id in $(aws_admin iam list-service-specific-credentials --user-name "$IAM_USER" \
    --service-name "$SERVICE_NAME" --query 'ServiceSpecificCredentials[].ServiceSpecificCredentialId' --output text); do
    aws_admin iam delete-service-specific-credential --user-name "$IAM_USER" --service-specific-credential-id "$id"
    echo "key $id: deleted"
  done
  for p in $(aws_admin iam list-user-policies --user-name "$IAM_USER" --query 'PolicyNames[]' --output text); do
    aws_admin iam delete-user-policy --user-name "$IAM_USER" --policy-name "$p"
    echo "inline policy $p: deleted"
  done
  aws_admin iam delete-user --user-name "$IAM_USER"
  echo "iam user $IAM_USER: deleted"
fi
rm -f "$ENV_FILE"
echo "local file $ENV_FILE: removed"
