# Day 7 teardown

Order matters: the cross-account layer goes first, then the edge to `none`, then the service. Account B resources are destroyed while `ENABLE_ACCOUNT_B` is still `true`; never flip it first.

`./fault.sh restore` is safe when no fault is active (it says so and changes nothing); run it first so `down.sh` does not warn.

```sh
cd aws_devops_sre/operator/labs
./fault.sh restore
./down.sh
./verify-teardown.sh --allow-edge
```

- `down.sh` asks once, then destroys `xacct` (connection, routes, rules, private zones, RAM share), puts `edge` on `origin_mode=none`, and destroys `service` (ALB, tasks, the partner service and NLB in B). Base (VPCs in A and B, ECR) and edge stay on purpose.
- `down.sh` and `verify-teardown.sh` warn when a fault record exists in `STATE_DIR`: run `./fault.sh restore` first.
- `verify-teardown.sh --allow-edge` accepts, in account B, **only** the base VPCs named `<prefix>-b` and `<prefix>-overlap`; anything else in B is a LEFTOVER. A clean run ends with a line starting `CLEAN:`. With B off in `lab.env` it prints `CLEAN for account A: ... account B was NOT checked`, which is not a statement about B, and it fails if any state still holds B resources.
- Safe to rerun after an interruption. If `down.sh` stops on xacct, rerun it: a destroy that reached some resources continues with the rest.
- The probe setting (`-var enable_probe=true`) goes away with the service layer; `down.sh` destroys it.

## Cost of leaving things up

Prices are from the README price table for ap-southeast-1 (AWS public price list published 2026-11-18 to 25).

- A Transit Gateway with two attachments bills $0.14 an hour plus $0.02 per GB; a partial hour is a full hour, and the VPC owner pays its attachment ([pricing](https://aws.amazon.com/transit-gateway/pricing/)). Overnight (10 hours) that is $1.40: `./day07/cost.sh 10 1`.
- Peering: AWS states "no charge to create a VPC peering connection" and that same-AZ transfer is free ([page](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html), read 2026-11-30); cross-AZ transfer for this Region: check.
- The partner NLB and its task in B bill while the service layer is up ($0.0252 per hour for the NLB, $0.0123 for the task).
- Private zones: rate not in the README price table (check on the [Route 53 pricing page](https://aws.amazon.com/route53/pricing/)).

## If B shows leftovers

Read the LEFTOVER line: it names the resource and the account. A VPC peering connection left in B means xacct was not destroyed: run `./tf.sh xacct destroy` with `ENABLE_ACCOUNT_B=true`. Do not delete B-side objects by hand while state still lists them. Never remove a member account as a shortcut; Day 0 links both AWS pages on closing one.

## Full removal (end of the track)

```sh
./down.sh --all
./verify-teardown.sh
```

The second command must end with a `CLEAN:` line and no `LEFTOVER` lines in both accounts and both Regions; if it says it could not check something, that is a failure, not a pass.
