# Day 6 teardown

If you go on to Day 7 within a few days, leave the stack as it is: Day 7's table (`./up.sh day7`) expects an internal ALB and the edge on `none`. Cost of leaving it: about $0.06 per hour (ALB $0.0252, two tasks $0.0246, two task public IPv4 addresses $0.010; README price table for ap-southeast-1) plus load-balancer capacity units. A VPC origin has no extra charge ([page](https://docs.aws.amazon.com/whitepapers/latest/aws-best-practices-ddos-resiliency/protecting-your-origin-bp1-bp5.html)).

## Tear down

If a fault drill is still active, run `./fault.sh restore` first (from `aws_devops_sre/operator/labs`). Then, always:

```sh
cd aws_devops_sre/operator/labs
./down.sh
./verify-teardown.sh --allow-edge
```

- `down.sh` asks once, applies the edge layer with `origin_mode=none` (the VPC origin must leave the distribution before it can be deleted: `DeleteVpcOrigin` answers 409 `CannotDeleteEntityWhileInUse` while a distribution uses it; the provider's behaviour here is `create_before_destroy` on the VPC origin, edge README), then destroys the service. The distribution stays on purpose; `--allow-edge` accepts, in account A, CloudFront distributions, ACM certificates, WAF log groups and the base layer. A VPC origin that survives is reported as a leftover.
- `./day06/lockdown.sh state` before `down.sh` shows what exists; after it, `state` stops with "is null" for the service outputs.
- Safe to rerun after an interruption. `down.sh` warns when a fault record exists in `STATE_DIR`.

## Return to the Day 4 and 5 shape instead

See the "Return path" in [`README.md`](README.md): edge `none`, service with the day table, edge `public_alb`. Do not run `./up.sh day7` before Day 7: it needs account B.

## Full removal (end of the track)

```sh
./down.sh --all
./verify-teardown.sh
```

The second command must end without `LEFTOVER` lines; a line saying it could not check something is a failure, not a pass.
