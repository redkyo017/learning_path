# Day 3 lab: scaling and safe deploy

Read [`../../content/day03.md`](../../content/day03.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed.
Time: lab steps 1 to 6 about 70 minutes, exercises 10, step 7 about 10, blind fault 25. Cost about $0.08 an hour at 2 tasks, about $0.14 at 6; blue/green doubles tasks while it bakes.
Needs the Day 2 helpers (`../day02/svc.sh`, `../day02/k6.sh`, `../day02/alb-log.sh`) and `../load/ramp.js`, `spike.js`, `deploy.js`.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `scaling.sh sample\|watch LABEL [SECS]\|activity [N]` | desired/running/CPU over time, scaling activity history | no |
| `scaling.sh highres on` | optional extra A: turns on 20-second CPU and memory metrics (CLI only; Terraform has no argument) | yes, asks first; starts a deployment |
| `scaling.sh highres check` | prints the `monitoring` field of the newest successful service revision | no |
| `bluegreen.sh status` | rule weights, target health, deployments, deployment alarms; ends with `SAFE TO DEPLOY: yes/no`; fails (non-zero) if any read fails or there are not exactly 2 alarms | no |
| `bluegreen.sh versions\|poll [S] [N]` | what ports 80 and 9001 answer, once or every S seconds | no AWS call |
| `bluegreen.sh bad-traffic [M]` | optional: sends `/status/500` to the test listener | no AWS call |
| `bluegreen.sh rollback` | `stop-service-deployment --stop-type ROLLBACK` for the one deployment in flight | yes, asks first |
| `../load/ramp.js`, `spike.js` | the 12-minute ramp (8 requests a second, 300 ms each) and the spike | no |

## Steps (short form; the day file has the details)

1. `./up.sh day3`. The day table sets `scaling_mode=none`.
2. `./tf.sh service apply -var scaling_mode=cpu`, `./day02/k6.sh ramp` (12 min), `./day03/scaling.sh watch cpu` in a second terminal, `scaling.sh activity`. Reset with `./day02/svc.sh count 2`.
3. Same with `-var scaling_mode=requests`.
4. Decision paragraph.
5. `out/service.local.tfvars` with `scaling_mode = "cpu"`, `deployment_strategy = "BLUE_GREEN"`, `bake_minutes = 1`; plan; apply (this deploys); `svc.sh wait 20`; `bluegreen.sh status`; read the plan-time error for `-var scaling_mode=requests`.
6. `check-live-blue.sh` (repeat `svc.sh redeploy` until it passes); `OLD=$(cat out/image_tag)`; `./build-push.sh d3-v2-HHMM`; `bluegreen.sh status` must say `SAFE TO DEPLOY: yes`; `./tf.sh service apply -var bake_minutes=10` with `k6 deploy` and `bluegreen.sh poll 2 150` running; in the bake, first check that the old task definition revision is not `INACTIVE` (if it is, do not roll back: put the old tag in `out/image_tag`, apply, then `redeploy` if green is live); then `rollback`, `svc.sh wait 20` and `check-live-blue.sh`; `echo $OLD > out/image_tag`.
7. Back to rolling: `out/service.local.tfvars` holds only `scaling_mode = "cpu"`; `./up.sh day3`; `svc.sh wait 20`; `check-live-blue.sh`.
8. Blind fault: `./fault.sh random --days 3-3`, `restore`, `reveal`; then `rm -f out/service.local.tfvars`.
9. Optional extras: A the 20-second policy, B the spike, 6d the alarm rollback.

## If something fails

| You see | Look at |
|---|---|
| `highres on` says an option is unknown | the AWS CLI is too old for `--monitoring`; update it (the version is a check) |
| the `cpu_highres` apply is rejected, or the policy never gets data | read the error; confirm `highres check` shows monitoring and the deployment finished; the metric is unavailable until all tasks emit at 20 s |
| `scaling.sh activity` says no scalable target | `scaling_mode` is `none` on this call: pass `-var scaling_mode=cpu` or use `out/service.local.tfvars` |
| `-var scaling_mode=...` seems ignored later | a `-var` lasts one call; the next plain call returns to the day table |
| `bluegreen.sh status` stops with an error | a read failed (permission, throttle) or the two alarms are not both found; it refuses to say "safe" on a partial answer: fix and rerun |
| the strategy apply is rejected | run `./day02/svc.sh redeploy`, wait, apply again; a stuck stage can last up to 24 hours: stop it with `bluegreen.sh rollback` |
| `poll` shows `-` for port 9001 | the test listener exists only with BLUE_GREEN, and admits `MY_IP_CIDR` only |
| `check-live-blue.sh` refuses right after `rollback` | the rollback is still running: `./day02/svc.sh wait 20`, then check again |
| the rollback stalls or fails on the old task definition | the revision should still be `ACTIVE` (the layer keeps old revisions); if it is `INACTIVE`: `echo $OLD > out/image_tag`, `./tf.sh service apply`, wait |
| `rollback` says nothing is running | the bake already ended; after the bake blue is gone, so deploy the previous tag again |
| `check-live-blue.sh` refuses | a deployment is still running or green is live: wait, or `./day02/svc.sh redeploy` and wait |
| `./up.sh day3` refuses | the same guard: make blue live first |
| `build-push.sh` says the tag exists | ECR tags are immutable: use a new suffix |
| `k6.sh` refuses an argument | only RATE, DURATION, SLOW_MS, PEAK, BURN_MS and KIND are accepted; the target is always the stack's ALB |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
