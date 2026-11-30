#!/usr/bin/env bash
# Create the course budget in account A or B: $15 a month, e-mail alerts when ACTUAL spend passes $10 and $15.
# Mutating (budgets:CreateBudget). Safe to rerun: an existing budget with the same name is left alone.
#
#   create-budget.sh A|B EMAIL
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: create-budget.sh A|B EMAIL     (B needs ENABLE_ACCOUNT_B=true)
Creates a monthly cost budget of 15 USD named <NAME_PREFIX>-budget in that account with two ACTUAL alerts
(more than 10 USD, more than 15 USD) sent to EMAIL. Credits and refunds are NOT netted out (IncludeCredit=false), so Free Tier credits cannot hide spend. No forecast alert: AWS needs about 5 weeks of usage
history before a forecast can fire. The e-mail address is sent to AWS and is not stored in any file here.
Needs labs/lab.env and a profile that may call budgets:CreateBudget.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 2 ] || { usage >&2; exit 2; }
which=$1; email=$2
case "$which" in A|B) ;; *) usage >&2; exit 2 ;; esac
case "$email" in
  *[!A-Za-z0-9._%+@-]*|''|*@*@*|@*|*@) die "that does not look like an e-mail address: $email" ;;
  *@*.*) ;;
  *) die "that does not look like an e-mail address: $email" ;;
esac

load_env
lab_clean_env
require_region
require_account "$which"
if [ "$which" = B ]; then acct=$ACCOUNT_B_ID; else acct=$ACCOUNT_A_ID; fi
aws_w() { if [ "$which" = B ]; then aws_b "$@"; else aws_a "$@"; fi; }

name=$NAME_PREFIX-budget
found=
found=$(aws_w budgets describe-budgets --account-id "$acct" --query "Budgets[?BudgetName=='$name'].BudgetName" --output text) || exit 1
if [ -n "$found" ] && [ "$found" != None ]; then
  ok "budget '$name' already exists in account $which; nothing changed."
  exit 0
fi

budget='{"BudgetName":"'"$name"'","BudgetType":"COST","TimeUnit":"MONTHLY","BudgetLimit":{"Amount":"15","Unit":"USD"},"CostTypes":{"IncludeCredit":false,"IncludeRefund":false}}'
subs='[
 {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":10,"ThresholdType":"ABSOLUTE_VALUE"},
  "Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$email"'"}]},
 {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":15,"ThresholdType":"ABSOLUTE_VALUE"},
  "Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$email"'"}]}
]'
aws_w budgets create-budget --account-id "$acct" --budget "$budget" --notifications-with-subscribers "$subs" || exit 1
ok "budget '$name' created in account $which: alerts at ACTUAL > 10 USD and > 15 USD. NOW open the verification e-mail, sign in to account $which, and check in the Budgets console that the recipient shows Active: an unverified address gets no alert."
