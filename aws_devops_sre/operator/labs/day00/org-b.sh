#!/usr/bin/env bash
# OPTIONAL. Create account B (the "partner" account) as a member of an AWS Organization whose management
# account is A. You need B only from Day 7. Read the Free-plan warning in content/day00.md FIRST.
#
#   org-b.sh status                  read-only: organization, member accounts, Free-plan state
#   org-b.sh create-org              turn A into an organization management account (mutating, asks first)
#   org-b.sh create-account EMAIL    ask Organizations to create B (mutating, asks first)
#   org-b.sh poll REQUEST_ID         read-only: progress of a create-account request (car-...)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: org-b.sh status | create-org | create-account EMAIL | poll REQUEST_ID
Account A becomes the management account: a lab shortcut, not a production design.
Stops when A already belongs to someone else's organization.
Closing a member account later is slow (see content/day00.md); this script never closes or removes one.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; '') usage >&2; exit 2 ;; esac
cmd=$1; shift

load_env
lab_clean_env
require_region
require_account A

# org_state: sets ORG_MASTER ("" when A is in no organization); dies when it cannot tell.
org_state() {
  local out rc=0
  ORG_MASTER=
  out=$(aws_a organizations describe-organization --query 'Organization.MasterAccountId' --output text 2>&1) || rc=$?
  if [ "$rc" -eq 0 ]; then ORG_MASTER=${out##*$'\n'}; return 0; fi
  case "$out" in
    *AWSOrganizationsNotInUseException*) return 0 ;;
    *) die "cannot tell whether A is in an organization: $out" ;;
  esac
}
guard_master() {
  [ -z "$ORG_MASTER" ] && return 0
  [ "$ORG_MASTER" = "$ACCOUNT_A_ID" ] || die "account A is a MEMBER of an organization managed by account $ORG_MASTER, not its own. Stop here: do not create account B. Keep ENABLE_ACCOUNT_B=false (Days 1-6 do not need B)."
}

case "$cmd" in
  status)
    org_state
    if [ -z "$ORG_MASTER" ]; then echo "organization: none (A is a standalone account)"
    elif [ "$ORG_MASTER" = "$ACCOUNT_A_ID" ]; then echo "organization: A is the management account"
    else echo "organization: A is a MEMBER of an organization managed by $ORG_MASTER (stop: see content/day00.md)"; fi
    if [ -n "$ORG_MASTER" ]; then
      aws_a organizations list-accounts --query 'Accounts[].[Id,Name,Status]' --output text || exit 1
    fi
    echo "--- Free-plan state: plan type (FREE or PAID), status, remaining credits in USD ---"
    aws_a freetier get-account-plan-state --query '[accountPlanType,accountPlanStatus,accountPlanRemainingCredits.amount]' --output text || echo "could not read it (the API may not be reachable from this Region or profile): open Billing > account plan in the console instead"
    ;;
  create-org)
    org_state
    guard_master
    [ -z "$ORG_MASTER" ] || { ok "A is already the management account; nothing changed."; exit 0; }
    cat >&2 <<'EOT'
READ THIS BEFORE YOU ANSWER.
AWS Free Tier Terms (https://aws.amazon.com/free/terms/, "Last Updated: July 9, 2025", read 2026-11-29):
  "If you are using an AWS Free Plan account and enroll in AWS Organizations, your account will be upgraded
   to a Paid Plan account, and you will no longer be able to use or earn credits offered under the Free Tier."
That sentence names Free Plan accounts. The page does not say whether it means a management or a member account,
nor what happens to the remaining sign-up credits of an account already on the Paid Plan (check).
The plans page says a Free plan upgrades automatically when you join Organizations. The billing page on general
promotional credits words credits differently (not read: check).
Run  ./day00/org-b.sh status  and look at the plan type, or open Billing > account plan in the console.
Safe default: do NOT create account B. Keep ENABLE_ACCOUNT_B=false (Days 1-6 need only A), or use an account
that is already on the Paid plan or has no credits left. This script never undoes this and never closes an account.
EOT
    printf 'To go on, type the account ID of A (%s) exactly: ' "$ACCOUNT_A_ID" >&2
    typed=; read -r typed || typed=
    [ "$typed" = "$ACCOUNT_A_ID" ] || die "the typed account ID did not match; nothing changed."
    aws_a organizations create-organization --feature-set ALL || exit 1
    ok "organization created with all features. Next: ./day00/org-b.sh create-account YOU+opslab-b@example.com"
    ;;
  create-account)
    [ $# -eq 1 ] || { usage >&2; exit 2; }
    email=$1
    case "$email" in
      *[!A-Za-z0-9._%+@-]*|''|*@*@*|@*|*@) die "that does not look like an e-mail address: $email" ;;
      *@*.*) ;;
      *) die "that does not look like an e-mail address: $email" ;;
    esac
    org_state
    [ -n "$ORG_MASTER" ] || die "A is in no organization yet. Run ./day00/org-b.sh create-org first (read its warning)."
    guard_master
    echo "The e-mail must not belong to any other AWS account. A real account is created and cannot be removed quickly." >&2
    confirm "Create account '$NAME_PREFIX-partner' with e-mail $email?" || die "not confirmed; nothing changed."
    aws_a organizations create-account --email "$email" --account-name "$NAME_PREFIX-partner" --query 'CreateAccountStatus.[Id,State]' --output text || exit 1
    ok "requested. It is asynchronous: copy the car-... id and run  ./day00/org-b.sh poll car-...  until it says SUCCEEDED."
    ;;
  poll)
    [ $# -eq 1 ] || { usage >&2; exit 2; }
    case "$1" in car-[a-z0-9]*) ;; *) die "request id looks like car-xxxxxxxx" ;; esac
    case "$1" in *[!a-z0-9-]*) die "request id looks like car-xxxxxxxx" ;; esac
    aws_a organizations describe-create-account-status --create-account-request-id "$1" \
      --query 'CreateAccountStatus.[State,AccountId,FailureReason]' --output text || exit 1
    ;;
  *) usage >&2; exit 2 ;;
esac
