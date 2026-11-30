# Day 8 teardown

Order matters: the cross-account layer goes first (endpoints before their services; the ALB is released from the NLB target group before it is deleted), then the edge to `none`, then the service. Account B resources are destroyed while `ENABLE_ACCOUNT_B` is still `true`.

First remove anything you built by hand in step 5, in reverse order (consumer association, share, service-network associations, service, target group, network). Terraform does not know about them, and `verify-teardown.sh` lists the Lattice objects it finds in B as leftovers.

```sh
cd aws_devops_sre/operator/labs
./fault.sh restore
./down.sh
./verify-teardown.sh --allow-edge
```

- `./fault.sh restore` is safe when no fault is active.
- `down.sh` asks once, destroys `xacct`, puts `edge` on `origin_mode=none`, destroys `service`. Base and edge stay on purpose.
- A clean run ends with a line starting `CLEAN:`. With B off in `lab.env` the line reads `CLEAN for account A: ... account B was NOT checked`, which says nothing about B, and the script fails if a state still holds B resources. `--allow-edge` accepts in account B only the two base VPCs `<prefix>-b` and `<prefix>-overlap`.
- If `down.sh` stops on xacct, read the error and rerun it. An ALB still registered in the NLB target group blocks the ALB delete: the layer removes the registration first, so a failure there means a half-finished earlier apply; rerun.
- The probe setting goes away with the service layer: `down.sh` destroys it.

## Cost of leaving things up

Prices are from the README price table for ap-southeast-1 (AWS public price list published 2026-11-18 to 25).

- PrivateLink both ways: about $0.1024 an hour (two endpoints in two zones at $0.013, plus an NLB in each account at $0.0252), $0.01 per GB. A month is about $74.76 for 1 GB: `./day07/cost.sh 730 1`. Hourly endpoint billing stops when the endpoint is deleted ([pricing](https://aws.amazon.com/privatelink/pricing/)).
- Lattice resource: at least $0.0685 an hour (endpoint $0.026, overlap NLB $0.0252, task $0.0123, public IP $0.005) plus the resource gateway's own rate (check); `./day07/cost.sh 730 1` prints the month with a `+`.
- A Lattice service is $0.0325 an hour and a resource in a service network $0.13 an hour (README price table, not re-verified).
- Private zones: rate not in the README price table (check on the [Route 53 pricing page](https://aws.amazon.com/route53/pricing/)).

## Full removal (end of the track)

```sh
./down.sh --all
./verify-teardown.sh
```

The second command must end with a `CLEAN:` line and no `LEFTOVER` lines in both accounts and both Regions; if it says it could not check something, that is a failure, not a pass. Never remove a member account as a shortcut; Day 0 links both AWS pages on closing one.
