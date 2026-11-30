#!/usr/bin/env bash
# Day 1 role drill, same account: a read-only role that trusts YOU (a named principal, not :root) and
# demands an external ID. Mutates IAM in account A only (two roles named <NAME_PREFIX>-d1-*), after the guard.
#
#   role-drill.sh create | show | assume | events | fix | delete
#   role-drill.sh break-external-id | break-principal | break-policy   (you choose the break)
#   role-drill.sh blind | reveal                                      (the script chooses; reveal tells you)
#   role-drill.sh create-target                                       (a bare role to import into Terraform)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: role-drill.sh create|show|assume|events|fix|delete|break-external-id|break-principal|break-policy|blind|reveal|create-target
  create        role <prefix>-d1-reader: trusts your own user/role ARN, needs ExternalId, read-only inline policy
  assume        assume-role with the external ID, then try one allowed and one denied call (read-only calls)
  show          print the trust policy and the inline policy as stored in IAM
  events        recent AssumeRole events from CloudTrail Event history (read-only; may lag, check)
  fix           put the trust policy and inline policy back as create wrote them
  break-*       change exactly one thing
  blind         break one thing at random and say nothing; reveal prints which, after you have diagnosed it
  create-target a role <prefix>-d1-imported with no policies, for the import drill
  delete        remove both roles (safe to rerun)
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; '') usage >&2; exit 2 ;; esac
cmd=$1; [ $# -eq 1 ] || { usage >&2; exit 2; }

load_env
lab_clean_env
require_region
require_account A

ROLE=$NAME_PREFIX-d1-reader
TARGET=$NAME_PREFIX-d1-imported
EXT=opslab-d1-ext          # not a secret: it teaches the pattern
POLICY_NAME=read-only
ROLE_ARN=arn:aws:iam::$ACCOUNT_A_ID:role/$ROLE
BLIND_FILE=$STATE_DIR/day1-blind.txt

# principal ARN of the caller (a user ARN, or the role behind an assumed-role session); refuses root
caller_principal() {
  local out arn rname
  out=$(aws_a sts get-caller-identity --query Arn --output text) || exit 1
  arn=${out##*$'\n'}; arn=${arn##*$'\t'}   # last line, last field (a CLI warning may come first)
  case "$arn" in
    *:root) die "you are the root user; root cannot assume roles. Use an IAM user or role." ;;
    arn:aws:iam::"$ACCOUNT_A_ID":user/*) printf '%s' "$arn" ;;
    arn:aws:sts::"$ACCOUNT_A_ID":assumed-role/*/*)
      rname=${arn#*:assumed-role/}; rname=${rname%%/*}
      aws_a iam get-role --role-name "$rname" --query Role.Arn --output text || exit 1 ;;
    *) die "cannot use caller '$arn' as a trusted principal (need an IAM user or an assumed role of account A)." ;;
  esac
}

trust_doc() { # trust_doc PRINCIPAL EXTERNAL_ID
  jq -n --arg p "$1" --arg e "$2" \
    '{Version:"2012-10-17",Statement:[{Effect:"Allow",Principal:{AWS:$p},Action:"sts:AssumeRole",Condition:{StringEquals:{"sts:ExternalId":$e}}}]}'
}
policy_doc() { # policy_doc ACTIONS_JSON_ARRAY
  jq -n --argjson a "$1" '{Version:"2012-10-17",Statement:[{Effect:"Allow",Action:$a,Resource:"*"}]}'
}
GOOD_ACTIONS='["ec2:DescribeVpcs","ec2:DescribeSubnets","ec2:DescribeSecurityGroups","elasticloadbalancing:Describe*","ecs:List*","ecs:Describe*"]'
BAD_ACTIONS='["ec2:DescribeSubnets","ecs:List*"]'

role_exists() { local o rc=0; o=$(aws_a iam get-role --role-name "$1" --query Role.Arn --output text 2>&1) || rc=$?
  [ "$rc" -eq 0 ] && return 0
  case "$o" in *NoSuchEntity*) return 1 ;; *) die "cannot tell whether role $1 exists: $o" ;; esac; }
need_role() { role_exists "$ROLE" || die "role $ROLE does not exist. Run: ./day01/role-drill.sh create"; }
set_trust() { aws_a iam update-assume-role-policy --role-name "$ROLE" --policy-document "$1" || exit 1; }
set_policy() { aws_a iam put-role-policy --role-name "$ROLE" --policy-name "$POLICY_NAME" --policy-document "$1" || exit 1; }

case "$cmd" in
  create)
    p=$(caller_principal) || exit 1
    if role_exists "$ROLE"; then ok "$ROLE already exists (use fix to reset it)."; exit 0; fi
    aws_a iam create-role --role-name "$ROLE" --assume-role-policy-document "$(trust_doc "$p" "$EXT")" \
      --description "opslab Day 1 drill" --tags "Key=Project,Value=$NAME_PREFIX" --query Role.Arn --output text || exit 1
    set_policy "$(policy_doc "$GOOD_ACTIONS")"
    ok "created $ROLE trusting $p with ExternalId. IAM changes can take a moment to apply: if the next call looks wrong, wait 10 seconds and try once more."
    ;;
  create-target)
    if role_exists "$TARGET"; then ok "$TARGET already exists."; exit 0; fi
    aws_a iam create-role --role-name "$TARGET" --description "opslab Day 1 import target" \
      --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ecs-tasks.amazonaws.com"},"Action":"sts:AssumeRole"}]}' \
      --query Role.Arn --output text || exit 1
    ok "created $TARGET by hand (no Terraform). Now adopt it: see labs/day01/README.md, step 'Import'."
    ;;
  show)
    need_role
    echo "--- trust policy"; aws_a iam get-role --role-name "$ROLE" --query Role.AssumeRolePolicyDocument --output json || exit 1
    echo "--- inline policy $POLICY_NAME"; aws_a iam get-role-policy --role-name "$ROLE" --policy-name "$POLICY_NAME" --query PolicyDocument --output json || exit 1
    ;;
  assume)
    need_role
    rc=0; creds=$(aws_a sts assume-role --role-arn "$ROLE_ARN" --role-session-name opslab-d1 --external-id "$EXT" \
      --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "assume-role FAILED:" >&2; printf '%s\n' "$creds" >&2
      echo "Next step: write your hypothesis, then read ./day01/role-drill.sh show and ./day01/role-drill.sh events." >&2
      exit 1
    fi
    creds=${creds##*$'\n'}   # a CLI warning may precede the value
    IFS=$'\t' read -r ak sk st <<<"$creds"
    asrole() { env -u AWS_PROFILE AWS_ACCESS_KEY_ID="$ak" AWS_SECRET_ACCESS_KEY="$sk" AWS_SESSION_TOKEN="$st" \
      AWS_REGION="$REGION" AWS_PAGER= AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true aws "$@"; }
    echo "--- who am I now"
    who=$(asrole sts get-caller-identity --query '[Account,Arn]' --output text) || exit 1
    echo "$who"
    case "$who" in "$ACCOUNT_A_ID"*) ;; *) die "assumed identity is not in account A; stopping." ;; esac
    echo "--- allowed call: ec2 describe-vpcs"
    asrole ec2 describe-vpcs --query 'Vpcs[].VpcId' --output text || echo "(denied or failed)"
    echo "--- call outside the policy: s3api list-buckets (a denial here is the expected result)"
    asrole s3api list-buckets --query 'Buckets[].Name' --output text || echo "(denied, as expected)"
    ;;
  events)
    command -v jq >/dev/null 2>&1 || die "jq not found"
    out=$(aws_a cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRole \
      --max-items 10 --query 'Events[].CloudTrailEvent' --output json) || exit 1
    echo "time / error code / role arn / session / error message (new events can lag: CloudTrail typically delivers within 15 minutes)"
    printf '%s\n' "$out" | jq -r '.[] | fromjson | [.eventTime, (.errorCode // "ok"), (.requestParameters.roleArn // "-"), (.requestParameters.roleSessionName // "-"), (.errorMessage // "-")] | @tsv' || die "could not read the events"
    ;;
  break-external-id) need_role; p=$(caller_principal) || exit 1; set_trust "$(trust_doc "$p" "wrong-external-id")"; ok "trust policy changed: one thing." ;;
  break-principal)   need_role; set_trust "$(trust_doc "$ROLE_ARN" "$EXT")"; ok "trust policy changed: one thing." ;;
  break-policy)      need_role; set_policy "$(policy_doc "$BAD_ACTIONS")"; ok "permission policy changed: one thing." ;;
  fix)
    need_role; p=$(caller_principal) || exit 1
    set_trust "$(trust_doc "$p" "$EXT")"; set_policy "$(policy_doc "$GOOD_ACTIONS")"
    rm -f "$BLIND_FILE"
    ok "trust and permission policies restored."
    ;;
  blind)
    need_role; p=$(caller_principal) || exit 1
    mkdir -p "$STATE_DIR" || die "cannot create $STATE_DIR"
    [ ! -f "$BLIND_FILE" ] || die "a blind break is already recorded ($BLIND_FILE). Run ./day01/role-drill.sh fix first."
    n=$(( $(date +%s) % 3 ))
    case "$n" in
      0) pick=external-id; set_trust "$(trust_doc "$p" "wrong-external-id")" ;;
      1) pick=principal;   set_trust "$(trust_doc "$ROLE_ARN" "$EXT")" ;;
      *) pick=policy;      set_policy "$(policy_doc "$BAD_ACTIONS")" ;;
    esac
    ( umask 077; printf '%s\n' "$pick" > "$BLIND_FILE" ) || die "cannot record the choice"
    echo "One thing about $ROLE was changed. You have 25 minutes: find it from evidence, fix it with your own commands, then run ./day01/role-drill.sh reveal."
    ;;
  reveal)
    [ -f "$BLIND_FILE" ] || die "nothing recorded."
    echo "The blind break was: $(cat "$BLIND_FILE"). Run ./day01/role-drill.sh fix to restore it."
    ;;
  delete)
    for r in "$ROLE" "$TARGET"; do
      role_exists "$r" || { echo "$r: not present"; continue; }
      pols=$(aws_a iam list-role-policies --role-name "$r" --query 'PolicyNames[]' --output text) || exit 1
      for pn in $pols; do [ "$pn" = None ] || aws_a iam delete-role-policy --role-name "$r" --policy-name "$pn" || exit 1; done
      aws_a iam delete-role --role-name "$r" || exit 1
      echo "$r: deleted"
    done
    rm -f "$BLIND_FILE"
    ;;
  *) usage >&2; exit 2 ;;
esac
