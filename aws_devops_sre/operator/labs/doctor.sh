#!/usr/bin/env bash
# Read-only preflight. Prints PASS/FAIL/WARN with a fix for each failure. Exit 1 on any FAIL.
# Calls only: aws --version, sts get-caller-identity, budgets describe-budgets.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

FAILS=0
pass() { echo "PASS  $*"; }
bad()  { echo "FAIL  $1"; [ -n "${2:-}" ] && echo "      fix: $2"; FAILS=$((FAILS+1)); }
note() { echo "WARN  $*"; }

[ -f "$LAB_ENV_FILE" ] || { echo "FAIL  lab.env not found at $LAB_ENV_FILE"; echo "      fix: cp labs/lab.env.example labs/lab.env, then fill it in"; exit 1; }
load_env

# --- aws CLI: executable and arm64 ---
AWS_OK=0
if ! command -v aws >/dev/null 2>&1; then
  bad "aws not found on PATH" "install arm64 CLI: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
elif ! aws --version >/dev/null 2>&1; then
  bad "aws is installed but cannot execute (wrong architecture?)" "install arm64 CLI (universal installer, v2.30.0 or later)"
else
  AWS_OK=1
  host=$(uname -m)
  desc=$(file -L "$(command -v aws)" 2>/dev/null || true)
  case "$desc" in
    *Mach-O*) case "$desc" in
        *arm64*) pass "aws CLI runs and is arm64-capable" ;;
        *) if [ "$host" = arm64 ]; then bad "aws CLI is not arm64 ($desc)" "install arm64 CLI: remove the x86_64 build and run the universal installer"; else pass "aws CLI runs"; fi ;;
      esac ;;
    *) pass "aws CLI runs (wrapper or script; architecture not inspected)" ;;
  esac
fi

# --- identity ---
A_VERIFIED=0; B_VERIFIED=0
check_account() { # A|B ; returns 0 only when the account matches and the caller is not root
  local w=$1 id prof out last acct arn rc=0
  if [ "$w" = A ]; then id=$ACCOUNT_A_ID; prof=$PROFILE_A; else id=$ACCOUNT_B_ID; prof=$PROFILE_B; fi
  case "$id" in 111111111111|222222222222|'') bad "lab.env not filled in: ACCOUNT_${w}_ID is a placeholder" "edit labs/lab.env"; return 1 ;; esac
  [ -n "$prof" ] || { bad "lab.env not filled in: PROFILE_$w is empty" "edit labs/lab.env"; return 1; }
  if [ "$w" = B ]; then
    if [ "$ACCOUNT_A_ID" = "$ACCOUNT_B_ID" ] || [ "$PROFILE_A" = "$PROFILE_B" ]; then
      bad "account B is the same account or profile as A" "give B its own ACCOUNT_B_ID and PROFILE_B in lab.env"; return 1
    fi
  fi
  [ "$AWS_OK" = 1 ] || { bad "cannot check account $w (aws unusable)" "fix the aws CLI first"; return 1; }
  out=$(_aws_exec "$prof" "$REGION" sts get-caller-identity --query '[Account,Arn]' --output text 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    bad "account $w: sts get-caller-identity failed with profile '$prof': $out" "aws sso login --profile $prof (or fix the profile)"; return 1
  fi
  last=${out##*$'\n'}   # ignore CLI warnings before the value
  acct=$(printf '%s' "$last" | cut -f1); arn=$(printf '%s' "$last" | cut -f2)
  if [ "$acct" != "$id" ]; then
    bad "account $w: profile '$prof' is '$acct', lab.env says $id" "fix PROFILE_$w or log in to the right account"; return 1
  fi
  pass "account $w matches ($id)"
  case "$arn" in
    *:root) bad "account $w: caller is the root user ($arn)" "use an IAM Identity Center or IAM user/role, never root"; return 1 ;;
  esac
  pass "account $w caller is not root"
}
# identity checks use the library's internal call (the wrappers refuse until require_account passes)
if check_account A; then A_VERIFIED=1; fi
if [ "$ENABLE_ACCOUNT_B" = true ]; then if check_account B; then B_VERIFIED=1; fi
else note "ENABLE_ACCOUNT_B=false: account B skipped; Days 7-9 need it"; fi

[ "$REGION" = ap-southeast-1 ] && pass "Region ap-southeast-1" || bad "REGION is '$REGION'" "set REGION=ap-southeast-1 in lab.env"

# --- tools ---
if command -v terraform >/dev/null 2>&1; then
  tv=$(terraform version 2>/dev/null | sed -n '1s/^[^0-9]*\([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')
  tmaj=${tv% *}; tmin=${tv#* }
  if [ -n "$tv" ] && { [ "$tmaj" -gt 1 ] || { [ "$tmaj" -eq 1 ] && [ "$tmin" -ge 11 ]; }; }; then pass "Terraform ${tmaj}.${tmin} (>= 1.11)"
  else bad "Terraform is too old or unreadable (need >= 1.11)" "upgrade Terraform to 1.11 or later"; fi
else bad "terraform not found" "install Terraform >= 1.11"; fi
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then pass "Docker is up"
else bad "Docker is not running" "start Docker Desktop (or colima) and rerun"; fi
for t in jq dig openssl; do
  if command -v "$t" >/dev/null 2>&1; then pass "$t present"; else bad "$t not found" "brew install $t"; fi
done

# --- budget (only with a verified account A) ---
if [ "$A_VERIFIED" = 1 ]; then
  require_account A   # same shell, so aws_a is allowed; account was just confirmed above
  rc=0; b=$(aws_a budgets describe-budgets --account-id "$ACCOUNT_A_ID" --query 'Budgets[].BudgetName' --output text 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then bad "budget check failed: $b" "grant budgets:ViewBudget to the learner role, then rerun"
  elif [ -n "$b" ] && [ "$b" != None ]; then pass "budget exists ($b)"
  else bad "no budget found in account A" "./day00/create-budget.sh A EMAIL (ACTUAL alerts at \$10 and \$15)"; fi
else note "budget check skipped: account A not verified"; fi
if [ "$ENABLE_ACCOUNT_B" = true ]; then
  if [ "$A_VERIFIED" = 1 ] && [ "$B_VERIFIED" = 1 ]; then
    require_account B
    rc=0; b=$(aws_b budgets describe-budgets --account-id "$ACCOUNT_B_ID" --query 'Budgets[].BudgetName' --output text 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then bad "account B budget check failed: $b" "grant budgets:ViewBudget to the learner role in B, then rerun"
    elif [ -n "$b" ] && [ "$b" != None ]; then pass "budget exists in account B ($b)"
    else bad "no budget found in account B" "./day00/create-budget.sh B EMAIL"; fi
  else note "account B budget check skipped: account A or B not verified"; fi
fi

# --- my IP ---
cur=$(curl -fsS --max-time 5 https://checkip.amazonaws.com 2>/dev/null | tr -d '[:space:]' || true)
if [ -z "$cur" ]; then bad "could not determine current public IP" "check your network, then rerun"
elif [ "$MY_IP_CIDR" = "$cur/32" ]; then pass "MY_IP_CIDR is current IP ($cur/32)"
else bad "MY_IP_CIDR is '$MY_IP_CIDR' but your IP is $cur/32" "set MY_IP_CIDR=$cur/32 in lab.env"; fi

[ -n "$DOMAIN_NAME" ] || note "DOMAIN_NAME is empty: custom-domain steps are skipped (optional)"

echo
if [ "$FAILS" -gt 0 ]; then echo "doctor: $FAILS check(s) failed"; exit 1; fi
echo "doctor: all checks passed"
