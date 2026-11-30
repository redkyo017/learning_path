# Day 2 lab: ALB + ECS under load

Read [`../../content/day02.md`](../../content/day02.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed.
Time: lab steps 1 to 5 about 81 minutes, exercises 9, blind fault 25. Cost about $0.08 an hour while the service layer is up.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `svc.sh url\|status\|events\|count N\|redeploy\|wait` | the ECS service and its target groups | `count` and `redeploy` only, after asking |
| `alb-log.sh fetch\|show\|count` | download the day's ALB access logs and parse them by position | no (S3 list and download only) |
| `k6.sh deploy\|ramp\|spike [NAME=value]` | runs `../load/*.js` with k6 in Docker against the ALB | no (HTTP load only) |
| `../load/deploy.js` | steady load, counts every non-200 (exit 99 if any) | n/a |

## Steps (short form; the day file has the details)

1. `./build-push.sh`, `./up.sh day2`, `./day02/svc.sh status`, then `curl` the URL from `./day02/svc.sh url`.
2. Fill the timers diagram from `layers/service/alb.tf`, `variables.tf` and `modules/ecs_service/main.tf`.
3. Terminal A `./day02/k6.sh deploy RATE=20 DURATION=8m`; terminal B `./day02/svc.sh redeploy` after 30 s, then `svc.sh wait` (a bake can add minutes). Record the stop sequence times. One variation: `SLOW_MS=45000`, `DURATION=10m`. Optional later: `-var dereg_delay=300`, `-var drain_seconds=0`, `-var stop_timeout=10`.
4. `/status/502`, `/slow?ms=70000`, `svc.sh count 0`, then the port drill (`-var app_port_override=9090 -var grace=300`, `count 1`, poll for 4 minutes). Restore with a plain `./tf.sh service apply` and `count 2`.
5. `alb-log.sh fetch`, `count`, `show '^50[234]$'`; query the ELB and Target 5xx metrics.
6. Optional: fault 04 by number (never picked by `random`).
7. Blind fault: `./fault.sh random --days 2-2`, then `restore` and `reveal`.

## Expected results (write your own prediction first; the table of answers is in `SOLUTION.md`)

- Step 1: version JSON, `ready`, 2 running tasks, both targets healthy within about 3 minutes.
- Step 3: k6 prints a result block with `not 200: N`.
- Step 5: the first log files appear 5 to 10 minutes after the requests.

## If something fails

| You see | Look at |
|---|---|
| `no image tag` from `up.sh` | run `./build-push.sh` first (it needs Docker running and `base` applied) |
| tasks never start, deployment loops | the image tag is missing from ECR or the task has no public IP; `./day02/svc.sh events` |
| `svc.sh wait` times out | `./day02/svc.sh status`: targets `unhealthy` or `unused`, then `events` |
| `k6.sh` says Docker is not running | start Docker Desktop and retry |
| k6 prints `status 0` counts | connection errors or timeouts from your laptop; check `curl $URL/` and your IP in `MY_IP_CIDR` (the ALB admits that address only) |
| `alb-log.sh fetch` finds no files | logs arrive in 5-minute files and can be late; wait and fetch again; the bucket expires files after 1 day |
| `./tf.sh service apply -var ...` plans changes you did not ask for | the day table applies on every call; read `tf.sh:` line it prints and the plan |
| `fault.sh` says a change is already active | `./fault.sh restore` first |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
