# Day 0 solution notes

## Expected doctor output (account B off, no domain)

```text
PASS  aws CLI runs and is arm64-capable
PASS  account A matches (111111111111)       <- your real ID shows here, not the placeholder
PASS  account A caller is not root
WARN  ENABLE_ACCOUNT_B=false: account B skipped; Days 7-9 need it
PASS  Region ap-southeast-1
PASS  Terraform 1.x (>= 1.11)
PASS  Docker is up
PASS  jq present  /  dig present  /  openssl present
PASS  budget exists (opslab-budget)
PASS  MY_IP_CIDR is current IP (...)
WARN  DOMAIN_NAME is empty: custom-domain steps are skipped (optional)
doctor: all checks passed
```

## Predictions

1. A binary that cannot run prints `bad CPU type in executable`; `file -L` shows `x86_64` only. Universal binaries list both.
2. The personal profile prints your personal 12-digit account; the ARN is a user (`:user/...`) or an assumed role (`:assumed-role/...`).
3. A Free Plan account that joins Organizations is upgraded to the Paid Plan automatically
   ([plans page](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html)). The Free Tier Terms
   ([terms](https://aws.amazon.com/free/terms/), "Last Updated: July 9, 2025", read 2026-11-29) add, about a Free Plan account that enrolls: "you will no longer be able to use or earn credits offered under the Free Tier."
   Scope: the sentence names Free Plan accounts; it does not say management or member account, nor what happens to the remaining sign-up credits of a Paid Plan account (check). The terms also say an Organization benefits from Offers of only one account.
   The plans page sentence "remaining credits ... applied to future AWS bills" is about expiry, not joining; the billing page on general promotional credits was not read (check).
   Safe default: keep B off, or use an account already on the Paid plan or without credits.
4. Typical first run: 2 to 4 FAILs (budget missing, MY_IP_CIDR stale, tool missing, lab.env placeholder). There is no right number.

## Exercise answers

1. Calls in `doctor.sh`: `aws --version`, `sts get-caller-identity` (A, and B when enabled), `budgets describe-budgets`. Network: those, plus `curl` to checkip.amazonaws.com.
2. A wrong profile never reaches a change: the account check fails first. That is the guard working.
3. About 48 x 0.08 = $3.84, no alert; the alert covers a forgotten month, teardown covers the weekend.
4. Any consistent five lines are fine.

## Check items (not settled by a page)

- Price of a budget in ap-southeast-1: check.
- `./day00/org-b.sh status` prints `accountPlanType`, `accountPlanStatus` and the remaining credits from `aws freetier get-account-plan-state` (fields per the [CLI reference](https://docs.aws.amazon.com/cli/latest/reference/freetier/get-account-plan-state.html)). Whether the API answers through ap-southeast-1: check. If the call errors, use Billing > account plan in the console.
- Budget alerts: the budget uses `IncludeCredit=false`, so credits do not hide spend. Only a verified (Active) e-mail recipient receives alerts ([email recipients](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-email-recipients.html)).
- Whether a learner-created B is in "All features" mode: `create-org` asks for `ALL`, which the CLI page documents as the default.
- `ThresholdType ABSOLUTE_VALUE` in the budget JSON: settled. The Budgets notification reference lists `PERCENTAGE | ABSOLUTE_VALUE` and says ABSOLUTE_VALUE notifies when you go over your total cost threshold ([reference](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-properties-budgets-budget-notification.html)). The first live run still checks the exact alert.
