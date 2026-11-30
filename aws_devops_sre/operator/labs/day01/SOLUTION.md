# Day 1 solutions

Read after you tried. Fault explanations live only here.

## Role drill: what each break does

| Command | What changed in IAM | What you see |
|---|---|---|
| `break-external-id` | trust policy now requires a different `sts:ExternalId` than the one the CLI sends | `assume` fails with `AccessDenied` on `sts:AssumeRole`; CloudTrail has an `AssumeRole` event with an error code and the role ARN |
| `break-principal` | trust policy names the role itself as the only principal, not you | `assume` fails with `AccessDenied`; `show` prints a principal that is not your caller ARN (compare with `sts get-caller-identity`) |
| `break-policy` | permission policy no longer holds `ec2:DescribeVpcs` | `assume` **succeeds**; the allowed-call line is denied |

`fix` puts all three back. A missing `--external-id` and a wrong value look alike from the caller's side: both are a trust-condition miss. `show` tells them apart only when you know what you sent.

### Decision tree for "assume-role is failing"

1. `aws sts get-caller-identity --profile NAME`: is the caller the identity you think it is?
2. `assume` itself fails: read `./day01/role-drill.sh events` (error code, role ARN, session name), then `show` for the trust policy: principal equals the caller ARN? condition value equals what you send? role name spelled with the right case?
3. `assume` works, a later call is denied: read the inline policy, then think of boundaries, session policies and SCPs (check: the AWS page on role troubleshooting lists them; its text was not read).
4. Change exactly one thing, retry once (allow a few seconds for IAM), record what the evidence said.

Cross-account adds two checks: the caller's own identity policy must allow `sts:AssumeRole` on the exact role ARN, and an assume that works for `:root` trust but fails for a user ARN means the principal differs
from the caller ([knowledge centre](https://repost.aws/knowledge-center/iam-switch-role)).

### Predictions

1. `:root` of account A: any identity in A, provided it also has permission to call `AssumeRole`. It does not mean the root user.
2. A named user in the trust policy: another user in the same account is denied.
3. Missing `--external-id` when the policy requires it: `AccessDenied` (the condition is not met).
4. `-/+` means replace. `+/-` is also replace, create first.
5. The second run fails with a lock error; the object is `<key>.tflock` in the bucket.

## Inventory: coverage checklist

Your version should cover at least: caller identity, VPCs, internet gateways, NAT gateways, Elastic IPs, load balancers, ECS clusters and services, CloudFront, WAF in both scopes, ACM in both Regions,
Route 53, S3, ECR, log groups. The reference also fails closed: a section that could not be read is reported and the exit status is 1. If your script printed "(none)" for an error, fix that first.
Do not use `resource-explorer-2 create-index`: it changes the account.

Exercise 3: for example `run "security groups open to the world" r ec2 describe-security-groups --query 'SecurityGroups[?IpPermissions[?IpRanges[?CidrIp==`0.0.0.0/0`]]].[GroupId,GroupName]' --output text`.

## Import: expected files

A pruned `drill/import/generated.tf` (yours may differ in order and extra arguments):

```hcl
resource "aws_iam_role" "imported" {
  name               = "opslab-d1-imported"
  description        = "opslab Day 1 import target"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}
```

Sequence: first plan `1 to import, 0 to add, 0 to change, 0 to destroy`; after apply, the next plan says `No changes`. A leftover `~` line means the configuration differs from the real role: adjust the file, never apply it blind.
If `inline_policy` or `managed_policy_arns` appear in the generated text, they take exclusive control of that kind of policy; this role has none, so delete them.
Never import a role that has policies you did not model.

## Plan cards

1. **In place.** Two more tasks start, nothing is replaced, nothing stops serving. Ask: does the load balancer and the subnet capacity cope with 4, and what does it cost.
2. **Replacement** of the load balancer and the listener (`-/+`, `# forces replacement` on `internal`). The DNS name changes (`known after apply`), so anything pointing to the old name (CloudFront origin, DNS record, health
   checks) breaks until updated, and clients get an outage during the swap. Ask: what refers to the name, can the new one be created first, is this the right Day 6 order? (Whether the real provider replaces an ALB on this change: check, brief 02.)
3. **Replacement, create first** (`+/-`). The new group is created before the old one is destroyed, so the name must differ (as it does here) or the create collides. Ask: what is attached to the group, and does a rule elsewhere reference its ID?
4. **Drift, then in place.** Someone added an SSH rule for `0.0.0.0/0` to the security group outside Terraform (inline `ingress`). The group ID is unchanged, so nothing is replaced; the plan removes the extra rule. Applying closes the hole. (Standalone `aws_security_group_rule` resources behave differently and some arguments force replacement, which is why the card uses the inline form.) Ask: who did it and why (CloudTrail), and is the rule really unwanted?
5. **Destroy of a bucket** because the `count` went to 0. The bucket and its objects can be lost (a bucket holding objects normally cannot be deleted unless forced; check the provider's `force_destroy`). Ask: why did count drop, and where does the data go?
6. **Import with a change.** One object is brought into state and one tag will be removed because the configuration lacks `Owner`. Ask: add the tag to the file so the plan is clean, rather than apply the removal.

Score: 6 of 6 means you named replacement vs in-place and the first question for every card. Re-do any you missed on Day 6, when the ALB moves to private subnets.

## Lock drill: what to record

- Second terminal: `Error acquiring the state lock` plus lock details (an ID, who, when). Exact text and fields: record yours; the HashiCorp page does not quote them.
- Objects under `day1/`: while the first apply waits at its prompt, a lock object whose name ends `.tflock` (the state object may not exist yet on a first apply: write down what you see). After you answer `yes` the lock object is gone and the state object is there.
- Exercise 4: Get, Put and Delete on the lock object, as the backend page says.

## Day 1 self-check

Without notes: draw the A-assumes-reader flow, name the two policies, say which `AccessDenied` is trust and which is permission, name the lock object, and read `-/+` aloud.
