# Day 6 lab: origin lockdown

Read [`../../content/day06.md`](../../content/day06.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed. A domain is optional.
Time: lab steps about 50 minutes plus 10 for deploy waits, exercises 30, then the 40-minute [Checkpoint 1](../../content/checkpoint1.md). Needs the image from Day 2 (`./build-push.sh`).

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `lockdown.sh state` | ALB scheme, the ALB security group's ingress (with the prefix list's name; flags `0.0.0.0/0`), the distribution's origins, the VPC origin status | no (describe/get calls) |
| `lockdown.sh dns` | what the ALB name resolves to: private (internal) or public addresses | no (`dig`) |
| `lockdown.sh wait-origin` | polls the VPC origin until `Deployed` (20 minutes at most) | no |

Reused from Day 4: `./day04/edge-probe.sh wait|status|headers|echo|direct`. The checkpoint is [`../../content/checkpoint1.md`](../../content/checkpoint1.md); its key is in a separate file that the checkpoint links after the test.

## The command block

Every `./tf.sh` call that touches a layer on Day 6 carries that layer's values, because the day table says `alb_internal=false` and `origin_mode=public_alb`. Never in a `.local.tfvars` file (`./up.sh` refuses `alb_internal`, `ingress_mode`, `origin_mode`, `cert_arn` there).
With a domain you pass no `cert_arn`: the day table supplies it.

```sh
./layers/service/check-live-blue.sh
./tf.sh edge plan -var origin_mode=none
./tf.sh edge apply -var origin_mode=none
./day04/edge-probe.sh wait
./tf.sh service plan -var alb_internal=true -var ingress_mode=vpc_origin
./tf.sh service apply -var alb_internal=true -var ingress_mode=vpc_origin
./tf.sh edge plan -var origin_mode=vpc_origin
./tf.sh edge apply -var origin_mode=vpc_origin
./day06/lockdown.sh wait-origin
./day04/edge-probe.sh wait
```

What will be replaced (expected from the `.tf` files; your plan decides): `aws_lb.main`, its main listener and the production listener rule are `-/+`; the ECS service and the ALB alarms are `~` in place; the prefix-list rule, target groups, log bucket and the security group itself are untouched. The edge `none` apply updates the distribution only; the last edge apply creates the VPC origin and changes the origin entry.

## What not to run

- `./up.sh day4`, `day5`, `day6` after the service step and before you decide to return: their table puts the public ALB back (`up.sh` puts edge on `none` itself, then replaces the ALB again). As the return path, `./up.sh day6` is exactly what you want.
- `./tf.sh service plan` or `apply` without the `-var` pair while edge is on `vpc_origin`: it plans the public ALB back, and applying it would replace the ALB under a live VPC origin (AWS says to disassociate a VPC origin before editing it).
- Any of the four variables in `labs/out/service.local.tfvars` or `edge.local.tfvars`.
- A `0.0.0.0/0` rule, even to test.

## Return path, or tear down

Back to the day table (edge first, then service, then edge; no `-var`, the table has the values; check `cat out/day` prints `day6`):

```sh
./layers/service/check-live-blue.sh
./tf.sh edge apply -var origin_mode=none
./tf.sh service apply
./tf.sh edge apply
```

`./up.sh day6` does the same with a prompt per layer and adds the edge `none` step itself. Or tear down: `./down.sh`, `./verify-teardown.sh --allow-edge` ([`teardown.md`](teardown.md)). If you continue to Day 7, leave everything up.

## Expected output shapes (not exact values)

- Before the move: `state` first line `internet-facing  active  <name>`; `dns` lists PUBLIC addresses (exit 1); `edge-probe.sh direct` says OK no connection (exit 0).
- After: `internal`; one `tcp 80-80 prefix lists=pl-...` rule (443 with a domain) and `pl-... is 'com.amazonaws.global.cloudfront.origin-facing'`; origin entry with `vpc origin id=vo-...`; VPC origin `Deployed http-only 80 443`; `dns` lists private addresses (exit 0); `direct` exit 0; `headers /healthz 2` returns `HTTP/2 200`.
- During the move, requests through CloudFront fail (placeholder origin, a 502 or 504: record which).

## If something fails

| You see | Look at |
|---|---|
| `edge output 'distribution_id' is null` | `./up.sh day6` did not finish |
| the third `edge plan` says it needs an internal ALB | expected before the service step; after it, run `./day06/lockdown.sh state` and check the ALB scheme |
| the service plan shows a replacement of target groups or the security group | stop; read which argument changed; it should only be the ALB, its listener and rule |
| `Client.RulesPerSecurityGroupLimitExceeded` | a second port was added for the prefix list (55 + 55 against 60) |
| VPC origin not `Deployed` after 20 minutes | free IPv4 in the private subnets, ALB `active`, an internet gateway on the VPC, supported ALB type (see Day 6); the error text without an internet gateway: check |
| `CannotDeleteEntityWhileInUse` on the VPC origin | the distribution still uses it: edge to `none` first |
| `dns` says "no IPv4 address" | the ALB name no longer exists (the ALB is mid-replacement), or `dig` is blocked here |
| `direct` answers or "port is OPEN" | read `state` first; a local 10.x network can answer for the private address |
| `COULD NOT READ` | the profile lacks a permission; the helper exits 1 on purpose |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
