# Day 1 — Accounts, identity, the map

Time: about 165 minutes (limit 180). No spaced review today: nothing to review yet.

| Block | Min |
|---|---|
| Concepts (this file) | 35 |
| Build and break (lab steps 1 to 6) | 90 |
| Blind fault (step 7) | 25 |
| Self-check | 15 |

Account B is not needed today. The role drill runs inside account A. On Day 7 you repeat it across accounts.

## Why this matters

Three things you do every week at work decide whether you can operate a stack: know who you are to AWS (identity), know what exists (the map), and
read a Terraform plan before it changes it. Cross-account work on Days 7 to 9 fails first on identity, so the role mechanics come first.
The labs bring up only the `base` layer today: VPCs, an image repository and roles. It costs about $0 (no NAT gateway, no load balancer).

## Predict first

Write these in a scratch file before you run anything.

1. A role trusts `arn:aws:iam::111111111111:root`. Who can assume it: the root user only, or any identity in that account? Is anything else needed?
2. The same role trusts one named user instead. You are a different user in the same account. What does `AssumeRole` return?
3. The trust policy demands `sts:ExternalId = abc`. You call `AssumeRole` without `--external-id`. Success, `AccessDenied`, or a different error?
4. You will be handed six plan excerpts. For each you must say: replacement or in-place, outage or not. Write now which symbol you think means "replace" (`+`, `~`, `-/+`).
5. Two people apply changes to the same S3-backed state at the same moment. What should happen? Which object in the bucket makes it happen?

## Core concepts

### Two policies on every role

A role has a **trust policy** (who may assume it) and **permission policies** (what the session may do). The CLI reference puts it this way: a trust policy
specifies "who" can assume the role, and a permissions policy specifies "what" can be done
([assume-role](https://docs.aws.amazon.com/cli/latest/reference/sts/assume-role.html)).
`AccessDenied` on `AssumeRole` is a trust or caller-side problem. `AccessDenied` on a later call is a permission problem. Keep them apart.

### Same account vs cross account

- **Same account:** the trust policy acts like a resource-based policy. "Add the user as a principal directly in the role's trust policy", and no identity
  policy is then needed ([assume-role](https://docs.aws.amazon.com/cli/latest/reference/sts/assume-role.html)). Identity and resource policies are a union
  ([evaluation logic](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_evaluation-logic-cross-account.html)).
- **Cross account:** both sides must allow. The caller needs an identity policy allowing `sts:AssumeRole` on the exact role ARN, **and** the role's trust policy must
  name the caller's account or identity ([knowledge centre](https://repost.aws/knowledge-center/iam-assume-role-error)). Day 7 does this for real.

Today's drill is the same-account version, so you learn trust, ExternalId and evidence before a second account adds noise.

### Which principal goes in the trust policy

A principal can be an account `:root`, a user ARN or a role ARN. `:root` means "principals in that account", not "the root user"; with it, "you might allow more
principals ... than you intended" ([security blog](https://aws.amazon.com/blogs/security/how-to-use-trust-policies-with-iam-roles/)). A named user or role is narrower.
Our drill role trusts exactly **your** principal. Role names are case sensitive when assuming
([troubleshooting](https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html)).

### ExternalId: a third-party pattern

ExternalId is for roles that a third party uses for several customers, and the console Switch Role cannot pass it; the CLI and SDK can
([third-party scenario](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_common-scenarios_third-party.html)). A role only you use does not need one. We add it
today anyway, because the `diag` roles in the `base` layer require one, and you should see exactly what a missing or wrong value looks like
(`aws sts assume-role --external-id`). It is a course choice, not a recommendation for your own roles. It is not a secret.

### Role chaining

A profile's `source_profile` can itself be a role profile; static credentials in a profile win over role settings. Chained sessions last at most one hour
([profiles](https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html), limit from the IAM best-practices page via the `aws-iam` skill; page not read).
On Days 7 to 9 you chain A to B.

### Evidence for a denied assume

Before you edit any policy, read what AWS recorded. CloudTrail logs `AssumeRole` with `requestParameters.roleArn`, `roleSessionName` and, on failure, an error code
([CloudTrail and IAM](https://docs.aws.amazon.com/IAM/latest/UserGuide/cloudtrail-integration.html)). Event history covers 90 days, and lookups are limited to two per second per
account per Region ([lookup-events](https://docs.aws.amazon.com/cli/latest/reference/cloudtrail/lookup-events.html)). CloudTrail "typically delivers management events within 15 minutes of an API operation"
([knowledge centre](https://repost.aws/knowledge-center/cloudtrail-logs-iam-user-activity), about delivery to a trail's S3 bucket; the delay of Event history lookups specifically: check), so a failure you cause now may not show for minutes.

### The map: read-only inventory

"Show me everything" is a set of describe and list calls per service. Resource Explorer needs an index per Region and creating the index changes the account, so
our script does not use it ([CLI reference](https://docs.aws.amazon.com/cli/latest/reference/resource-explorer-2/index.html)). It lists the entry points (load balancers, CloudFront,
Elastic IPs, hosted zones) and what costs by the hour (NAT gateways, addresses). An empty answer is not the same as "I could not read it": the script says `COULD NOT READ`
and exits 1.

### Reading a plan

A plan is a list of verbs. The legend Terraform prints at the top: `+` create, `-` destroy, `~` update in place, `-/+` replace (destroy, then create), `+/-` replace
with create first. A `# forces replacement` comment names the argument that caused it. `(known after apply)` means AWS will invent the value, so anything that uses it may
change too. The six cards in the lab are invented excerpts that use the real notation; the real answer for a real argument always comes from the plan on your screen.

### Importing what already exists

An `import { to = ...  id = ... }` block plus a plan run with `-generate-config-out=generated.tf` writes a starting configuration for an existing resource. The output file must not
already exist, and the generated text may need pruning: a "Conflicting configuration arguments" error still writes the file, and you delete one argument and plan again
([import guide](https://developer.hashicorp.com/terraform/language/import/generating-configuration)). `id` needs the Terraform 1.5 feature; the identity-based form needs 1.12, above this course's 1.11 floor, so we use `id =`.

### State locking in S3

The S3 backend's `use_lockfile` setting (default `false`) writes a lock object named `<key>.tflock` next to the state. It needs `s3:GetObject`, `s3:PutObject` and `s3:DeleteObject`
on that lock object; DynamoDB locking "is deprecated and will be removed in a future minor version"; bucket versioning is "highly recommended" for state recovery
([S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)). The page does not give the locked-state error text: the drill records it.

## AWS guidance

### Recommendations

1. **Give the caller's side an explicit `sts:AssumeRole` allow on the exact role ARN** for cross-account use, and do not rely on the trust policy alone
   ([knowledge centre](https://repost.aws/knowledge-center/iam-assume-role-error)).
2. **Trust a specific principal ARN, not `:root`**, when only one identity needs the role ([security blog](https://aws.amazon.com/blogs/security/how-to-use-trust-policies-with-iam-roles/)).
3. **Pin `allowed_account_ids`** in the provider and, for the S3 backend, in the backend block (backend argument per the [S3 backend page](https://developer.hashicorp.com/terraform/language/backend/s3)).
4. **Diagnose a denied assume from CloudTrail first**, in the account that made the call ([IAM and CloudTrail](https://docs.aws.amazon.com/IAM/latest/UserGuide/cloudtrail-integration.html)).
5. **Never put `iam:PassRole` on `Resource: "*"`** in a lab policy: with a create or update permission on a compute service (ECS `RegisterTaskDefinition` included) it is privilege
   escalation ([PassRole](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_use_passrole.html)). You will see it when ECS tasks use roles.
6. **Say plainly that A as management account is a lab shortcut** ([best practices](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_best-practices_mgmt-acct.html)).

### Use cases

- **A central ops team reads a workload account without long-lived keys:** a role in the workload account trusts the ops account; staff assume it for temporary credentials
  ([tutorial](https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html)).
- **"Who changed this?" during an incident:** look up `AssumeRole` and resource events in CloudTrail Event history by user name or role session name
  ([knowledge centre](https://repost.aws/knowledge-center/view-iam-history)).
- **Adopt hand-built resources into Terraform:** an `import` block and `-generate-config-out` ([import guide](https://developer.hashicorp.com/terraform/language/import/generating-configuration)).

### Practice

- Cross-account roles tutorial, CLI half: [delegate access across accounts](https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html) (skip the console half; cost $0 as far as I know, no price page read).
- Knowledge-centre drill: [AccessDenied on assume-role](https://repost.aws/knowledge-center/iam-assume-role-error): break the trust, the source policy and the role-name case, then read CloudTrail.
- Knowledge-centre drill: [switch role: principal vs account root](https://repost.aws/knowledge-center/iam-switch-role).
- Terraform: [generating configuration](https://developer.hashicorp.com/terraform/language/import/generating-configuration).

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| Who am I? | `Account`, `Arn` | `aws sts get-caller-identity --profile NAME` |
| Why did `AssumeRole` fail? | CloudTrail `errorCode`, `requestParameters.roleArn` | `./day01/role-drill.sh events` |
| What does the role trust? | trust policy JSON | `./day01/role-drill.sh show` |
| Did the role session act as the role? | `Arn` contains `assumed-role/<role>/<session>` | `./day01/role-drill.sh assume` |
| What exists in this account? | one section per service, exit 0 only if all were read | `./day01/inventory.sh` |
| What will Terraform do? | plan symbols, `# forces replacement`, summary line | `./tf.sh base plan` |
| Who holds the state lock? | lock object `<key>.tflock`, error from the second run | `./day01/drill-tf.sh lock plan` |

## Lab

Full text, expected output and fixes: [`labs/day01/README.md`](../labs/day01/README.md). Answers: [`labs/day01/SOLUTION.md`](../labs/day01/SOLUTION.md).
Run everything from `aws_devops_sre/operator/labs`. Terraform on a layer runs only through `./up.sh` and `./tf.sh`; the two drill directories run through `./day01/drill-tf.sh`.

### Step 1 - bring up `base` and read its plan (10 min)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day1
```

`up.sh` shows the plan and asks before applying. **Read it before you answer.** Predict: how many resources, any replacement, any outage? After the apply:

```sh
./tf.sh base output
```

### Step 2 - role trust and ExternalId, same account (20 min)

```sh
./day01/role-drill.sh create
./day01/role-drill.sh show
./day01/role-drill.sh assume
```

Expected: you assume `opslab-d1-reader`, your identity reads `assumed-role/opslab-d1-reader/opslab-d1`, `describe-vpcs` works, `list-buckets` is denied (that denial is the read-only
policy working). Now break and observe, one change at a time. After each, predict first, then run `assume`, write what you saw, and restore:

```sh
./day01/role-drill.sh break-external-id
./day01/role-drill.sh assume
./day01/role-drill.sh fix
```

Repeat with `break-principal` and `break-policy`. For each, write: does `assume` fail or does a later call fail? Do **not** expect CloudTrail yet: CloudTrail typically delivers management events within
15 minutes ([knowledge centre](https://repost.aws/knowledge-center/cloudtrail-logs-iam-user-activity); the delay of Event history lookups specifically: check). After all three breaks, and ideally after step 3 or 4, read the events once:

```sh
./day01/role-drill.sh events
```

Match each failed event (error code and message) to the break you made and the time you wrote down.
IAM changes can take a moment; if a result looks stale, wait 10 seconds and rerun once.
Optional: add a profile `opslab-reader` to `~/.aws/config` with `role_arn` of that role, `source_profile = opslab-a` and `external_id = opslab-d1-ext`, and run `aws sts get-caller-identity --profile opslab-reader`.

### Step 3 - write the inventory, then compare (20 min)

First write your own, from memory and the Evidence map, in a scratch file (`labs/out/` is git-ignored; use any editor you have, for example `nano out/my-inventory.sh` or `code out/my-inventory.sh`):

```sh
mkdir -p out
touch out/my-inventory.sh
```

Rules: describe, list and get calls only; go through `aws_a` after `load_env` and `require_account A` (read `lib/common.sh`, the rules at the top). Then run the reference and diff the
coverage, not the style:

```sh
./day01/inventory.sh
```

Expected on a fresh account: one `== caller` line and sections ending in `(none)` except VPCs, internet gateways and ECR. Exit 0 only when every section was read. Which sections did you miss?

### Step 4 - import one hand-made resource (15 min)

```sh
./day01/role-drill.sh create-target
./day01/drill-tf.sh import init
./day01/drill-tf.sh import plan -generate-config-out=generated.tf
```

Open `labs/day01/drill/import/generated.tf`. Prune it to what you would write by hand (hint in the README). Then:

```sh
./day01/drill-tf.sh import plan
./day01/drill-tf.sh import apply
./day01/drill-tf.sh import plan
```

Target: the first plan says `1 to import`, the last says `No changes`. Never leave a plan with unexplained `change` lines after an import.

### Step 5 - six plan-reading cards (15 min)

Open [`labs/day01/plan-cards.md`](../labs/day01/plan-cards.md). For each card write: in place or replace, what stops serving traffic or loses data, what would you ask before applying.
Answers are in `SOLUTION.md`; read them only after all six.

### Step 6 - S3 `use_lockfile` drill (10 min)

```sh
./day01/drill-tf.sh lock bucket-create
./day01/drill-tf.sh lock init
./day01/drill-tf.sh lock apply
```

The bucket is not versioned and holds a few bytes; its price is not priced here (check), and the teardown deletes it. Leave the apply at its `Enter a value:` prompt. In a **second terminal**:

Raw `aws` commands in the day files use profile `opslab-a`, Region `ap-southeast-1` and the name `opslab`: replace them if yours differ, and add `--region ap-southeast-1` where a line has none.

```sh
cd aws_devops_sre/operator/labs
./day01/drill-tf.sh lock plan
aws s3 ls s3://opslab-d1-state-YOUR_ACCOUNT_A_ID/day1/ --profile opslab-a
```

Record the error text and the object names you see. Then type `yes` in the first terminal, rerun the plan, and note that the lock object is gone.

### Step 7 - blind fault (25 min, no AI)

```sh
./day01/role-drill.sh fix
./day01/role-drill.sh blind
```

One thing about the role was changed. Find it from evidence, fix it with your own commands, then `./day01/role-drill.sh reveal`. Write down which clue told you first.

## Exercises

### Exercise 1 — Trust matrix

For each trust policy and caller, write `allowed` or `denied` and the reason, before the drill: (a) principal `:root` of A, caller is any user in A that has `sts:AssumeRole` permission; (b) principal `:root`
of A, caller is a user in A with no `sts:AssumeRole` permission; (c) principal is user U, caller is user V of the same account; (d) principal is user U, caller is U, no `--external-id` while the trust policy requires one.

**Hint:** an account principal lets any identity in that account assume the role only if that identity also has the permission ([knowledge centre](https://repost.aws/knowledge-center/iam-switch-role)). Same-account named
principals need no identity policy.

**Solution sketch:** (a) allowed; (b) denied (account principal still needs the caller's permission); (c) denied, U is not V; (d) denied, the condition is not met. Then check (c) and (d) with `break-principal` and `break-external-id`.

### Exercise 2 — Write your decision tree

After the blind fault, write the first three commands you ran, what each result ruled out, and which clue told you first. Then draw the tree you would use next time for "assume-role is failing".

**Hint:** start from one question: does `assume` itself fail, or does a later call fail?

**Solution sketch:** a failing `assume` points to the trust side and the caller side; a working `assume` followed by a denied call points to the permission side. Read the stored policies and the
CloudTrail event, then change one thing. The full tree is in `SOLUTION.md`.

### Exercise 3 — Extend the inventory

Add two sections your first version lacked (for example security groups open to `0.0.0.0/0`, and public ENIs). Keep it read-only and bash 3.2 compatible (no associative arrays, no `mapfile`).

**Hint:** `aws ec2 describe-security-groups --query` with a JMESPath filter on `IpPermissions[].IpRanges[].CidrIp`.

**Solution sketch:** add `run "..." r ec2 describe-security-groups --query '...'` lines to `inventory.sh`, so the guard and the failure counting come for free. Run it and check it exits 0.

### Exercise 4 — What does the lock need?

You move the state bucket to another account's role. List the exact S3 permissions on which objects, and what happens if only `s3:PutObject` is granted on the lock object.

**Hint:** backend page, "permissions" for `use_lockfile`.

**Solution sketch:** `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `<key>.tflock`, plus the usual state-object rights. With only Put the lock is taken and cannot be released or read:
expect an error at lock or unlock (exact text: check, record it).

## Anti-patterns

- **Trusting `:root` "to keep it simple".** It widens who can assume the role to every identity that holds the permission.
- **Editing the trust policy first when `AssumeRole` fails.** Read the CloudTrail event, then change exactly one thing.
- **Using the console to test a role that needs an ExternalId.** Switch Role cannot pass it.
- **`iam:PassRole` on `*`.**
- **Running Terraform straight in a layer.** Use `./up.sh` or `./tf.sh`; they check the account first.
- **Calling `resource-explorer-2 create-index` inside an "inventory".** An inventory must not change what it measures.
- **Applying after glancing at "Plan: N to change".** Read each `-/+` and each `forces replacement`.
- **Hiding "COULD NOT READ" behind "(none)".** An unread section is not an empty one.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws sts get-caller-identity --profile WORK_PROFILE
aws iam list-roles --query 'Roles[].RoleName' --profile WORK_PROFILE
aws iam get-role --role-name SOME_ROLE --query 'Role.AssumeRolePolicyDocument' --profile WORK_PROFILE
aws cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRole --max-items 5 --profile WORK_PROFILE
```

Questions: which roles trust `:root`? Which trust policies carry an `ExternalId` condition? Do not put the company account in `lab.env` and do not run `inventory.sh` there without permission.

## With / without AI

- **Without AI:** predictions, the first 20 minutes of the blind fault, the six plan cards, your own `inventory.sh`.
- **With AI, after your own attempt:** ask an assistant to review your `inventory.sh` for missed services, to explain a Terraform error after you wrote your hypothesis, or to look up a
  CLI flag through the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)).

## Done when

- [ ] `./up.sh day1` applied `base`, and you can say what each part of its plan was.
- [ ] `role-drill.sh assume` works, you broke and fixed each of the three things, and once the events arrived you matched the failed `AssumeRole` events to your breaks (if none arrived yet, note it and look again later).
- [ ] You wrote your own inventory, ran the reference, and listed what you missed. `inventory.sh` exits 0.
- [ ] One role was imported and the final plan says `No changes`.
- [ ] All six plan cards answered before you read the answers; note your score.
- [ ] You recorded the state-lock error text and the lock object name.
- [ ] You solved the blind fault, named the first clue, and the role is restored.
- [ ] Your Day 1 predictions are compared with reality (one sentence on the largest miss).

## Teardown

Today's extra resources are two IAM roles and one S3 bucket. The `base` layer stays up on purpose. Steps and order: [`labs/day01/teardown.md`](../labs/day01/teardown.md).
Next: [Day 2](day02.md). `./build-push.sh` needs the `base` layer from today.
