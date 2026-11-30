# Day 0 lab: pre-flight

Read [`../../content/day00.md`](../../content/day00.md) first (it holds the Free-plan warning and the full step text).
Everything is run from `aws_devops_sre/operator/labs`, so the paths below start from there. Nothing here creates anything that bills by the hour.

| File | What it does | Changes AWS? |
|---|---|---|
| `day00/create-budget.sh A YOUR_EMAIL` / `create-budget.sh B YOUR_EMAIL` | $15 monthly budget, ACTUAL alerts at $10 and $15, in that account (B only once it exists) | yes (Budgets) |
| `day00/org-b.sh status` | organization and Free-plan state | no |
| `day00/org-b.sh create-org` / `create-account EMAIL` | optional, account B; create-org makes you type A's account ID after the Free Tier warning | yes, asks first |
| `day00/org-b.sh poll car-...` | progress of the account creation | no |
| `doctor.sh` | preflight | no |

## Steps

0. Tools: `command -v terraform docker jq dig openssl curl`; install what is missing (`brew tap hashicorp/tap`, `brew install hashicorp/tap/terraform jq bind`, `brew install --cask docker-desktop`, then open Docker once). Allow 15 to 30 minutes if you must.
1. Check the CLI: `uname -m`, `command -v aws`, `file -L "$(command -v aws)"`, `aws --version`. Expect arm64 and a version line.
2. Pick the profile for account A and check it: `aws sts get-caller-identity --profile NAME` (not root, personal account).
3. `cp lab.env.example lab.env`, then fill `ACCOUNT_A_ID`, `PROFILE_A`, `MY_IP_CIDR` (from `curl -fsS https://checkip.amazonaws.com`, plus `/32`).
4. `./day00/create-budget.sh A YOUR_EMAIL`, then open the verification e-mail while signed in to account A and check the Budgets console shows the recipient as Active (a Pending recipient gets no alert; the link expires after 12 hours, then use Resend verification).
5. Optional, only after reading the Free-plan warning in the day file (enrolling A in Organizations can end Free Tier credits; the safe default is to skip B): `./day00/org-b.sh status`, then `create-org`, `create-account`, `poll`.
6. Write the domain decision.
7. `./doctor.sh` until `doctor: all checks passed`.

## If a step fails

| You see | Look at |
|---|---|
| `bad CPU type in executable` | step 1: install the arm64 CLI, then `hash -r` |
| `doctor` says `lab.env not filled in` | placeholders `111111111111` or `222222222222` are still in `lab.env` |
| `profile 'X' is 'N', lab.env says M` | `PROFILE_A` points at another account; fix the profile name |
| `caller is the root user` | sign in as an IAM user or role |
| `MY_IP_CIDR is ... but your IP is ...` | your address changed; update `lab.env` |
| `budget check failed` | the profile may not call `budgets:ViewBudget`; check its permissions |
| `./day00/org-b.sh` says A is a MEMBER of an organization | stop; keep `ENABLE_ACCOUNT_B=false` |

## Done when

See the checklist in the day file. Solutions and expected output: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
