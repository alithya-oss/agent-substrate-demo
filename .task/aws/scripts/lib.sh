#!/usr/bin/env bash
# Shared settings and helpers for the AWS tasks. Sourced, never executed.
# Never prints a credential: key material is only held in shell variables and written to ENV_FILE.

# The demo account id and its SSO profile are never in the repository. Set them in the
# environment, or in AWS_ENV_FILE (outside the repository, KEY=value lines):
#   AWS_PROFILE=<SSO profile>
#   EXPECTED_ACCOUNT=<12-digit account id>
# The environment wins over the file. The file is read, never sourced.
AWS_ENV_FILE="${AWS_ENV_FILE:-$HOME/.config/agent-substrate-demo/aws.env}"
env_file_value() {
  [[ -f "$AWS_ENV_FILE" ]] || return 0
  sed -n "s/^$1=//p" "$AWS_ENV_FILE" | tail -n 1
}
AWS_PROFILE="${AWS_PROFILE:-$(env_file_value AWS_PROFILE)}"
AWS_REGION="${AWS_REGION:-ca-central-1}"
BEDROCK_MODEL_ID="${BEDROCK_MODEL_ID:-ca.anthropic.claude-haiku-5-5}"
EXPECTED_ACCOUNT="${EXPECTED_ACCOUNT:-$(env_file_value EXPECTED_ACCOUNT)}"
IAM_USER="${IAM_USER:-agent-substrate-demo-bedrock}"
POLICY_NAME="${POLICY_NAME:-bedrock-invoke-haiku-ca}"
# Regions served by the inference profile (ca.* stays in Canada).
MODEL_REGIONS="${MODEL_REGIONS:-ca-central-1 ca-west-1}"
KEY_DAYS="${KEY_DAYS:-7}"
TAG_KEY="project"
TAG_VALUE="agent-substrate-demo"
ENV_FILE="${ENV_FILE:-$HOME/.config/agent-substrate-demo/bedrock.env}"
export SERVICE_NAME="bedrock.amazonaws.com"

die() { echo "error: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required"; }

# Admin calls use the SSO profile; a Bedrock key in the environment must not interfere.
unset AWS_BEARER_TOKEN_BEDROCK AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PAGER=""

aws_admin() { aws --profile "$AWS_PROFILE" --region "$AWS_REGION" "$@"; }

# Print the identity and refuse to continue on any other account.
require_account() {
  need aws
  [[ -n "$AWS_PROFILE" && "$EXPECTED_ACCOUNT" =~ ^[0-9]{12}$ ]] \
    || die "set AWS_PROFILE and EXPECTED_ACCOUNT (12 digits) in the environment or in $AWS_ENV_FILE"
  local account arn
  read -r account arn < <(aws_admin sts get-caller-identity --query '[Account,Arn]' --output text) \
    || die "cannot authenticate with profile $AWS_PROFILE (try: aws sso login --profile $AWS_PROFILE)"
  echo "profile=$AWS_PROFILE region=$AWS_REGION account=$account"
  echo "identity=$arn"
  [[ "$account" == "$EXPECTED_ACCOUNT" ]] \
    || die "account is $account, expected $EXPECTED_ACCOUNT. Refusing to continue."
}

# Foundation model id behind a geographic profile id (ca.anthropic.x -> anthropic.x).
foundation_model_id() { echo "${BEDROCK_MODEL_ID#*.}"; }

policy_document() {
  local fm resources="" r
  fm="$(foundation_model_id)"
  for r in $MODEL_REGIONS; do
    resources+="\"arn:aws:bedrock:${r}::foundation-model/${fm}\","
  done
  cat <<JSON
{"Version":"2012-10-17","Statement":[
{"Sid":"BearerToken","Effect":"Allow","Action":"bedrock:CallWithBearerToken","Resource":"*"},
{"Sid":"InvokeModel","Effect":"Allow","Action":["bedrock:InvokeModel","bedrock:InvokeModelWithResponseStream"],
"Resource":[${resources}"arn:aws:bedrock:${AWS_REGION}:${EXPECTED_ACCOUNT}:inference-profile/${BEDROCK_MODEL_ID}"]}]}
JSON
}

# True when the IAM user exists and carries the project tag.
user_is_ours() {
  local v
  v="$(aws_admin iam list-user-tags --user-name "$IAM_USER" \
    --query "Tags[?Key=='${TAG_KEY}'].Value | [0]" --output text 2>/dev/null)" || return 1
  [[ "$v" == "$TAG_VALUE" ]]
}

user_exists() { aws_admin iam get-user --user-name "$IAM_USER" >/dev/null 2>&1; }
