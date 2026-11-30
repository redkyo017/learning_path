# Day 1 lab: identity, the map, plan reading

Read [`../../content/day01.md`](../../content/day01.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed.
Time: build and break about 90 minutes, blind fault 25.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `role-drill.sh` | create, show, assume, break, fix, delete the roles `<prefix>-d1-reader` and `<prefix>-d1-imported` | yes: IAM in account A only, after the account guard |
| `inventory.sh [A\|B]` | read-only map of an account | no (describe, list, get only) |
| `drill-tf.sh import\|lock ...` | Terraform for the two drills (not a layer) | yes: a role (import), a state bucket (lock) |
| `drill/import/`, `drill/lock/` | the two small Terraform directories | n/a |
| `plan-cards.md` | six plan excerpts | no |

Commands for the layer (`./up.sh day1`, `./tf.sh base output`) are in the day file.

## Steps (short form; the day file has the expected output)

1. `./doctor.sh`, then `./up.sh day1`. Read the plan, apply, `./tf.sh base output`.
2. `./day01/role-drill.sh create`, `show`, `assume`. Then one `break-*` at a time, each followed by `assume` and `fix` (note the time of each). Read `events` once at the end: CloudTrail can lag by minutes.
3. Write `out/my-inventory.sh` yourself, then `./day01/inventory.sh`. It exits 0 only when every section was read.
4. Import: `role-drill.sh create-target`, `drill-tf.sh import init`, `... import plan -generate-config-out=generated.tf`, prune `drill/import/generated.tf`, `plan`, `apply`, `plan`.
   Pruning hint: keep `name`, `assume_role_policy` and `description`; delete computed values (`arn`, `id`, `create_date`, `unique_id`) and anything Terraform reports as an error.
   Leave `inline_policy`, `managed_policy_arns` and `force_detach_policies` out of the file unless the plan asks for them.
5. Plan cards: [`plan-cards.md`](plan-cards.md).
6. Lock drill: `drill-tf.sh lock bucket-create`, `lock init`, `lock apply` (stop at the prompt), then in a second terminal `lock plan`.
7. Blind fault: `role-drill.sh fix`, `role-drill.sh blind`; find it; `role-drill.sh reveal`.

## If something fails

| You see | Look at |
|---|---|
| `lab.env not filled in` | run Day 0 first |
| `refusing 'aws ...': run require_account` | you ran a command outside the scripts; use the script |
| `COULD NOT READ` in `inventory.sh` | the profile lacks a permission for that service; the script exits 1 on purpose |
| `generated.tf` already exists | delete it or choose a new path; Terraform will not overwrite it |
| `Conflicting configuration arguments` | delete one of the two named arguments, plan again |
| `Error acquiring the state lock` in the lock drill | expected in step 6 while the other terminal waits |
| bucket name rejected | `NAME_PREFIX` must stay lower-case; the bucket is `<prefix>-d1-state-<account id>` |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
