# base layer

VPC A (10.60.0.0/16: 2 public, 2 private subnets), optional VPC B (10.61.0.0/16) and overlap VPC in B (10.60.0.0/16, the same range as VPC A, so a plain peering or Transit Gateway route to it does not work; Transit Gateway 1:1 NAT can translate it, see the overlap section of [`../xacct/README.md`](../xacct/README.md)), ECR repo (immutable tags), ECS execution/task/infrastructure roles, and the read-only `diag` roles. Cost is about $0: there is no NAT gateway, and private subnets have no default route.

```sh
cd aws_devops_sre/operator/labs
./tf.sh base plan
./tf.sh base apply
```

`lab.env` holds PROFILE_A, ACCOUNT_A_ID, NAME_PREFIX, REGION and ENABLE_ACCOUNT_B.

Run every command from `aws_devops_sre/operator/labs/` through `./tf.sh` (it checks the accounts, builds the identity variables from `lab.env`, applies the current day's settings from `labs/out/day`,
then `labs/out/base.local.tfvars` if you made one, then any `-var` you pass). Do not run bare `terraform apply`. Do not create a `terraform.tfvars` here: `tf.sh` warns about it because Terraform would load it behind the script's back.
`tf.sh` also derives `diag_principal_arns` from the identity you are signed in as (an IAM user, or the IAM role behind an assumed-role session; it refuses root). `./up.sh day1` does the same plan, confirm and apply for you.

- `enable_account_b = false` (default): nothing is created in B, the B outputs are `null`, and `profile_b` / `account_b_id` may be empty. The `aws.partner` provider is configured to fail closed (dummy key, no profile): it can never reach account A or any real account.
- **Removing B: destroy the B resources while `enable_account_b` is still `true`** (for example `./tf.sh base destroy -target=<address>` on the B resources, or a full `./tf.sh base destroy`), and only then set it to `false`. Flipping the flag first leaves B's resources in state with a provider that cannot reach them: plan/apply errors, and setting the flag back to `true` recovers.
- Subnets in A and B use the same AZ IDs (`az_ids`), not AZ names.
- Tasks run in the public subnets (they need an IGW to pull images); private subnets are for internal ALB/NLB/endpoint ENIs.
- `diag` roles require `sts:ExternalId` = `diag_external_id`. The B role trusts the A role, and the A role may assume only the B role, so chain A then B. The diag policy is describe/get/list only (no S3 objects, SSM parameters, Secrets Manager values, DynamoDB items or SQS messages). Residual exposure: describe/get calls can still reveal ECS task-definition env values, log contents, EC2 user data, and CloudFront origin custom headers and function code. Never put secrets in task env.
- Offline check: `terraform init -backend=false && terraform test` (mock providers, no AWS calls).

Teardown: see `../../teardown.md` and destroy this layer last.
