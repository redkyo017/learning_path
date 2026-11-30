# Day 0 — Pre-flight

Time: about 60 minutes on a Mac that already has the tools (add 15 to 30 minutes if you must install Terraform, Docker, jq or the CLI). Today is not a normal day: no spaced review, no blind fault, no build-and-break. You make
the tools, profiles and budget safe, then run `doctor.sh` until it is green.
Account B is optional today: every account-B step says so, and you can skip all of them until Day 7.

| Block | Min |
|---|---|
| Read: why, predict, concepts | 15 |
| Tools, CLI architecture and profiles | 15 |
| Budget | 10 |
| `lab.env` and `doctor.sh` | 10 |
| Optional: account B (extra, only if you want it now) | 15 to 30 |
| Domain decision and self-check | 10 |

## Why this matters

Your terminal may be logged in to your company's AWS account. One wrong profile and a lab changes the wrong place.
Everything later in this track trusts the checks you set up today: which account a profile really is, that
the CLI runs on your Mac, and that a bill alarm exists before the first load balancer starts.

Your installed `aws` was known to be an x86_64 build that cannot run on this Apple-silicon Mac. A tool that
cannot run is a cheap problem today and an expensive one at 23:00 on Day 3.

## Predict first

Before any command, write four lines in a scratch file (not in the repo). Do not look anything up.

1. Is the `aws` on your PATH arm64, x86_64, or something that cannot run? Write the command you would use to find out.
2. Which of your profiles is the personal account, and what does `aws sts get-caller-identity` print for it?
3. If your personal account is on the AWS Free plan and you create an organization, what happens to the plan? (Guess; the warning below answers it.)
4. How many `FAIL` lines will `doctor.sh` print on your first run? Write a number.

You compare these with reality in the self-check.

## Core concepts

### One terminal, several accounts

A profile is a name in `~/.aws/config` that points to credentials or to a role. The lab never uses the default
profile. `lab.env` names the profile for account A (`PROFILE_A`), and every script checks that this profile
really is the account ID in `lab.env` before it changes anything. This guard compares account IDs only: if you put your company's
account ID in `lab.env`, you have defeated it. Use personal accounts only.

### Role profiles: no keys in files

A profile for a role uses `role_arn` plus `source_profile` (or `credential_source`); role settings live only in the config
file ([config reference](https://docs.aws.amazon.com/cli/v1/topic/config-vars.html),
[assume-role setup](https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html)). The base profile holds your
sign-in, the role profile holds no secret. Today only account B needs one, and only if you create it.

### Root is not allowed

Root cannot switch roles: "You cannot switch to a role when you sign in as the AWS account root user"
([tutorial](https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html)). `doctor.sh` fails when the caller ARN
ends in `:root`. Use an IAM user, or IAM Identity Center (`aws configure sso`) which is recommended but not required here.

### CLI architecture

From v2.30.0 the macOS installers are universal binaries that run natively on Apple silicon, no Rosetta
([announcement](https://aws.amazon.com/blogs/devops/introducing-universal-installers-for-aws-cli-v2-on-macos/)). Detecting an old x86_64
install is not covered by any AWS page I read, so the check is local: `file -L` names the CPU of the binary, and running `aws --version`
proves it executes. `doctor.sh` does both.

### Budgets: what an alert can and cannot do

An ACTUAL alert fires once per period when spend first passes the threshold. A forecast alert can fire more than once and
needs "approximately 5 weeks of usage data" before it can trigger
([best practices](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html)).
So this course uses **ACTUAL alerts at $10 and $15** and no forecast alert. A budget alert tells you after the money is spent.
The real protection is teardown every session. Price of the budget itself in ap-southeast-1: check (no pricing page read).

### Account B and the Free-plan warning

> **Read before you create anything.** Enrolling a Free Plan account in AWS Organizations ends the Free Plan and the Free Tier credits.
>
> - AWS Free Tier Terms ([terms](https://aws.amazon.com/free/terms/), "Last Updated: July 9, 2025", read 2026-11-29): "If you are using an AWS Free Plan account and
>   enroll in AWS Organizations, your account will be upgraded to a Paid Plan account, and you will no longer be able to use or earn credits offered under the Free Tier."
>   The sentence names **Free Plan accounts**. The page does not say whether it means a management or a member account, and it does not say what happens to the remaining
>   sign-up credits of an account that is already on the Paid Plan: check. The same terms say an Organization can benefit from Free Tier Offers of only one account.
> - Plans page ([Free plan page](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html), read 2026-11-29): Free plans "will automatically upgrade to paid plan if
>   you join AWS Organizations". Its sentence "Any remaining credits from your free account plan are automatically applied to future AWS bills" belongs to the paragraph about upgrading
>   **after the plan expires**, not to joining an organization. The billing page on general promotional credits ("Redeem your AWS Promotional Credits") words credits differently and was not read: check.
> - **Safe default:** do not create account B. Keep `ENABLE_ACCOUNT_B=false` (Days 1-6 need only A), or use an account that is already on the Paid plan or has no credits left.
>   Create B only when you have decided you can lose the Free Tier credits of A.

Creating B does three things you cannot quickly undo:

- A becomes the **management account** of an organization. That is a lab shortcut. AWS says to avoid deploying workloads in the management
  account ([best practices](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_best-practices_mgmt-acct.html)). Production keeps it empty.
- `CreateAccount` makes a real account. It does not collect a payment method or contact details, and removing the account later needs them
  ([CLI reference](https://docs.aws.amazon.com/cli/latest/reference/organizations/create-account.html)).
- **Closing a member account is slow.** It stays visible as `CLOSED` for up to 90 days and counts toward your account limit meanwhile
  ([close page](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_close.html)). The two AWS pages about freeing the quota
  differ in tone: the knowledge-centre article says to remove the member **before** closing
  ([article](https://repost.aws/knowledge-center/control-tower-account-quota-error)); the remove-account page lists what you must provide first and a
  4-day minimum age ([remove page](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_remove.html)). Read both before you
  decide. This track never presents deleting a member account as quick, and no script here closes or removes one.

Default limit: 10 accounts per organization, and a closed one still counts
([quotas](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html)).

Stop conditions:

- **A belongs to someone else's organization** (a company account, for example): stop. `org-b.sh` refuses.
- **You already have a second account**: it works only if it is already in A's organization, or you give an admin role in it that A may assume.
  Then it needs its own budget (`./day00/create-budget.sh B YOUR_EMAIL`).

### Domain: yes or no

`DOMAIN_NAME` in `lab.env` is optional. Decide once, now.

| | With a domain | Without |
|---|---|---|
| Needs | A public Route 53 hosted zone in A for the name (or its parent) | Nothing |
| Day 4 | Real ACM DNS validation, HTTPS end to end | CloudFront default domain; a local `openssl` TLS drill on your Mac (self-signed certificate, name mismatch, expiry, chain); validation is a written exercise |
| Days 7-9 | The ALB runs HTTP:80 either way, so you drop HTTPS | Same |
| Cost | Hosted zone and domain fees: check (not priced here) | None |

You can add a domain later, between days. Without one, nothing is lost except live certificate validation.

## AWS guidance

### Recommendations

1. **Create account B from A with `CreateAccount`**, not by invitation, so the `OrganizationAccountAccessRole` exists. An invited account does not get it
   automatically ([page](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access-cross-account-role.html)).
2. **Pin `allowed_account_ids` on every Terraform provider.** "List of allowed AWS account IDs to prevent you from mistakenly using an incorrect one"
   ([provider docs](https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/index.html.markdown)). The layers here do it.
3. **Keep a budget in every account that costs money**, with ACTUAL alerts; up to 10 email recipients and one SNS topic per alert, and SNS email
   recipients must confirm ([budget actions](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-action-configure.html)).
4. **Use roles with temporary credentials, not long-lived keys**, where you can ([role profiles](https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html)).
   Your personal account uses IAM-user keys today; moving to Identity Center is a recommendation, not a requirement.

### Use cases

- **Training account guardrail:** a monthly budget with an ACTUAL alert, so a forgotten NAT gateway shows up in days, not at month end
  ([budgets best practices](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html)).
- **Break-glass into a member account:** `OrganizationAccountAccessRole` gives management-account principals admin rights in the member
  ([page](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access-cross-account-role.html)). Day 1 builds the narrow read-only
  alternative.

### Practice

- AWS CLI install, macOS section: [install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html). The installer script is the
  recommended route; it installs for the current user under `$HOME/.local/share/aws-cli` with a link in `$HOME/.local/bin`.
- Profile and role setup drill: [assume-role setup](https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html).
- Console tutorial for the later cross-account role work (Day 1 and Day 7): [delegate access across accounts](https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html).

## Evidence map

| Question | Command (read-only) | What proves it |
|---|---|---|
| Does the CLI run, and on which CPU? | `file -L "$(command -v aws)"`, `aws --version` | `Mach-O ... arm64` and a version line |
| Which account is this profile? | `aws sts get-caller-identity --profile NAME` | `Account` equals the ID you expect; `Arn` does not end in `:root` |
| Is a budget there? | `aws budgets describe-budgets --account-id ID` | A budget named `opslab-budget` |
| Am I a member of another organization? | `./day00/org-b.sh status` | `organization: none` or `A is the management account` |
| Is the lab ready? | `./doctor.sh` | `doctor: all checks passed` |

## Lab

Same steps with more detail, expected output and fixes: [`labs/day00/README.md`](../labs/day00/README.md). Answers: [`labs/day00/SOLUTION.md`](../labs/day00/SOLUTION.md).
All blocks are zsh-safe. Run them from `aws_devops_sre/operator/labs`.

### Step 0 - tools (5 min if present, 15 to 30 if not)

```sh
command -v terraform docker jq dig openssl curl
terraform version
docker info > /dev/null && echo docker-up
```

`doctor.sh` fails for every tool that is missing: Terraform 1.11 or later, a running Docker, `jq`, `dig`, `openssl`. On a clean Mac with [Homebrew](https://brew.sh):

```sh
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
brew install jq bind
brew install --cask docker-desktop
```

- Terraform comes from HashiCorp's tap ([install page](https://developer.hashicorp.com/terraform/install), "1.17.2 (latest)" when read 2026-11-29); the plain `terraform` formula is not used.
- `docker-desktop` is the current cask name ([cask page](https://formulae.brew.sh/cask/docker-desktop), version 4.100.1 when read 2026-11-29). Open Docker Desktop once, accept its prompts, and wait until it says it is running.
- `bind` provides `dig`; `openssl` ships with macOS. If a formula name has changed, `brew search NAME` finds it (check).
- Budget the extra 15 to 30 minutes if you must install.

### Step 1 - what `aws` do you have? (5 min)

```sh
cd aws_devops_sre/operator/labs
uname -m
command -v aws
file -L "$(command -v aws)"
aws --version
```

- `uname -m` should print `arm64`. `file -L` should say `Mach-O 64-bit executable arm64` (a universal binary says both `x86_64` and `arm64`).
- `bad CPU type in executable` means the x86_64 build. Install the current CLI (2.30.0 or later is universal) with the recommended script from the
  [install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html); it installs for your user under `$HOME/.local`:

  ```sh
  curl -fsSL https://awscli.amazonaws.com/v2/install.sh | bash
  ```
- After installing, run `hash -r` so zsh forgets the old path, then repeat the four commands. If `command -v aws` still shows `/usr/local/bin/aws` and
  `readlink /usr/local/bin/aws` points into `/usr/local/aws-cli`, that is a system install from the old package. Either put `$HOME/.local/bin` first on your PATH
  or remove the old one. Do not remove anything whose `readlink` you did not read.

### Step 2 - the profile for account A (10 min)

```sh
aws configure list-profiles
aws sts get-caller-identity --profile YOUR_PERSONAL_PROFILE
```

Pick the profile whose `Account` is your personal account and whose `Arn` is a user or an assumed role, not `...:root`. If none exists you need an IAM user (not root) with access keys, or IAM Identity Center:
in the console create the user, then run `aws configure --profile opslab-a` and paste its keys, or run `aws configure sso --profile opslab-a`. Allow 10 more minutes. The name `opslab-a` matches `lab.env.example`.

**Which permissions?** For this personal lab account attach `AdministratorAccess` to that IAM user. The labs create IAM roles, VPCs, load balancers, ECS, CloudFront, WAF, budgets and (optionally) an organization, and a hand-picked policy for all of that is a project of its own. The reasons it is acceptable here: the account is yours and empty, the budget alerts at $10 and $15, and every script checks the account ID first. It is **never** acceptable for a company account. The alternative recommended here is IAM Identity Center (`aws configure sso`) with an administrator permission set; either way `doctor.sh` rejects root.

### Step 3 - `lab.env` (5 min)

```sh
cp lab.env.example lab.env
curl -fsS https://checkip.amazonaws.com
```

Edit `lab.env`: `ACCOUNT_A_ID`, `PROFILE_A`, and `MY_IP_CIDR=<that address>/32`. Leave `ACCOUNT_B_ID`, `PROFILE_B` and `ENABLE_ACCOUNT_B=false` as they are for now.
`lab.env` is git-ignored; never commit it. The placeholders `111111111111` and `222222222222` are rejected until you replace them. `NAME_PREFIX` (default `opslab`) must be 2 to 16 characters: a lower-case letter first, then lower-case letters, digits and hyphens. Once something is built, the scripts refuse a changed `ACCOUNT_A_ID`, `ACCOUNT_B_ID` or `NAME_PREFIX`: put the old value back, run `./down.sh --all`, then change it.

### Step 4 - the budget (5 min)

```sh
./day00/create-budget.sh A YOUR_EMAIL
```

It creates a $15 monthly budget in account A with ACTUAL alerts at more than $10 and more than $15, and does nothing if it already exists. AWS sends a verification e-mail from an `@aws.com` address. Open the link **while signed in to account A**, within 12 hours (the link expires 12 hours after it was sent; choose Resend verification for a new one). Then open the Budgets console and check the recipient shows **Active**: only verified addresses receive alerts, and `doctor.sh` cannot see this ([email recipients](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-email-recipients.html)). If it stays Pending, a policy may deny `notifications-contacts:CreateEmailContact`, `SendActivationCode`, `ListEmailContacts` or `ActivateEmailContact`; fix that and choose Resend verification.

### Step 5 - optional: account B (15 to 30 min; skip freely)

Re-read the Free-plan warning in Core concepts first. `create-org` repeats it and makes you type A's account ID. Then:

```sh
./day00/org-b.sh status
```

Read the `organization:` line and the Free-plan output. If A is a member of another organization, stop. If A is on the Free plan and you are not willing to be on the
paid plan, stop. Otherwise:

```sh
./day00/org-b.sh create-org
./day00/org-b.sh create-account you+opslab-b@example.com
./day00/org-b.sh poll car-REPLACE_WITH_THE_ID_PRINTED
```

Each mutating command asks first. The e-mail must not belong to another AWS account (plus-addressing usually works; check with your mail provider).
When `poll` says `SUCCEEDED`, note the new account ID. Add the profile to `~/.aws/config` (replace the placeholder with the new ID):

```ini
[profile opslab-b]
role_arn = arn:aws:iam::222222222222:role/OrganizationAccountAccessRole
source_profile = opslab-a
region = ap-southeast-1
```

Your account-A principal also needs permission to call `sts:AssumeRole` on that role ARN; an admin user has it. Then set `ACCOUNT_B_ID`, `PROFILE_B` and
`ENABLE_ACCOUNT_B=true` in `lab.env`, or leave it `false` until Day 7: with it true from Day 2, the service layer also builds a partner NLB, task and public IP in B ($0.0425 an hour). B needs its own budget before it runs anything: once B exists, set `ENABLE_ACCOUNT_B=true` (the script refuses while it is `false`), then run `./day00/create-budget.sh B YOUR_EMAIL` (`doctor.sh` checks it when `ENABLE_ACCOUNT_B=true`).

### Step 6 - the domain decision (5 min)

Write the five lines from Exercise 4 into your notes. If you choose a domain, set `DOMAIN_NAME` in `lab.env` only when a public hosted zone for it exists in A.

### Step 7 - doctor (10 min)

```sh
./doctor.sh
```

Fix each `FAIL` using its `fix:` line and rerun. Expected end: `doctor: all checks passed`. With `ENABLE_ACCOUNT_B=false` you see
`WARN  ENABLE_ACCOUNT_B=false: account B skipped`, and with an empty `DOMAIN_NAME` a second `WARN`. Both are fine.

## Exercises

### Exercise 1 — Read the doctor before you run it

Open `labs/doctor.sh`. List every AWS API call it makes and every check that needs the network. Predict which `FAIL` a missing budget produces.

**Hint:** search the file for `aws_a`, `_aws_exec` and `curl`.

**Solution sketch:** `sts get-caller-identity` per account, `budgets describe-budgets`, plus `curl` to checkip.amazonaws.com. A missing budget gives
`FAIL no budget found in account A` with the fix text. Nothing in the file changes anything.

### Exercise 2 — Wrong profile, safe failure

Temporarily set `PROFILE_A` in `lab.env` to a profile of a different account (not your company account; a second personal one, or a profile that does not exist).
Run `./doctor.sh`. Write what it tells you before you restore the file.

**Hint:** the message names the profile, the account it actually is, and the account `lab.env` expects.

**Solution sketch:** `account A: profile 'X' is 'N', lab.env says M` or a failed `sts get-caller-identity`. Either way nothing was changed. Restore `lab.env`.

### Exercise 3 — The cost of the first mistake

You forget to tear down for one weekend (48 hours). Using the price table in [`../README.md`](../README.md), estimate the cost of one ALB, two arm64 Fargate tasks, 1 LCU and 4 public IPs.
Which budget alert fires, if any?

**Hint:** the README arithmetic gives about $0.08 an hour for that set.

**Solution sketch:** 48 h x about $0.08 is about $3.84 (my arithmetic from the README table). That is below $10, so no alert fires. The alert is a backstop, not a teardown
substitute.

### Exercise 4 — Write the domain decision

In five lines: domain or no domain, what you give up without one, and the one condition under which you will add one later.

**Hint:** reread the table in Core concepts; count what changes on Day 4 only.

**Solution sketch:** A good answer names Day 4 (live validation vs written exercise), says Days 7-9 are HTTP:80 either way, and names a trigger such as "after Day 4 if I own a spare
domain".

## Anti-patterns

- **Using the default profile.** The wrapper scripts refuse it; ad hoc commands should too. Always pass a profile you named.
- **Putting your company account ID in `lab.env`.** The guard then protects nothing.
- **Creating account B "just in case".** It is slow to undo. Days 1-6 do not need it.
- **Joining an organization on the Free plan without reading the warning.** The plan upgrade is automatic and the Free Tier credits can no longer be used or earned.
- **Skipping the budget because "I will tear down".** The alert covers the day you forget.
- **Fixing a doctor `FAIL` by editing `doctor.sh`.** A failing check is information; fix the cause.

## Try at work (read-only)

Follow your company's policy before you run anything in the company account. If it is allowed, these only read:

```sh
aws sts get-caller-identity --profile WORK_PROFILE
aws organizations describe-organization --profile WORK_PROFILE
aws budgets describe-budgets --account-id WORK_ACCOUNT_ID --profile WORK_PROFILE
```

Questions to answer for yourself: which principal type are you (user, assumed role)? Is the company account part of an organization? Does a budget exist and who gets the alert?
Do not put the company account ID in `lab.env`.

## With / without AI

- **Without AI:** the four predictions, the domain decision, reading `doctor.sh` output.
- **With AI, after you try:** ask the AWS Knowledge MCP server for the install steps for your macOS version, or what an Organizations error means after you wrote your own guess
  (see [`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)).

## Done when

- [ ] `file -L "$(command -v aws)"` says arm64 and `aws --version` runs.
- [ ] `./doctor.sh` prints `doctor: all checks passed` (account B `WARN` is fine).
- [ ] A budget named `opslab-budget` exists with ACTUAL alerts at $10 and $15, and the console shows its e-mail recipient as **Active** (not Pending).
- [ ] You wrote the domain decision.
- [ ] Your four predictions are compared with what happened; one sentence on the biggest miss.
- [ ] If you created B: `./day00/org-b.sh poll` says `SUCCEEDED`, the `opslab-b` profile resolves to B, and you have read both account-closing pages.

## Teardown

Nothing hourly is running. The budget stays (it is the course's alarm). See [`labs/day00/teardown.md`](../labs/day00/teardown.md) for deleting the budget at the end of the track and
for what to do about account B. Next: [Day 1](day01.md).
