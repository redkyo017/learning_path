# Day 2 — ALB + ECS under load

Time: 180 minutes (limit 180), counted below. Day 2 is the first run of the `service` layer: expect the first live errors here and report them.

| Block | Min |
|---|---|
| Spaced review (Day 1) | 15 |
| Concepts (this file) | 35 |
| Lab steps 1 to 5 (build and up 12, timers 6, deploy runs 28, break 25, logs 10) | 81 |
| Exercises (on paper, Exercise 4 needs the logs) | 9 |
| Blind fault (step 7) | 25 |
| Self-check | 15 |

Step 6 (optional named drill) is outside the 180 minutes. Rolling deployments with alarms stay IN_PROGRESS through a bake after the tasks are steady (the AWS page says "less than 5 minutes" and contradicts itself on whether you can set it: **check**), so every `./day02/svc.sh wait` can take several minutes longer than the tasks need.

Account B is not needed. You need Day 1's `base` layer, Docker running, and `k6` (it runs in Docker, nothing to install).

## Why this matters

Your work stack is ALB + ECS Fargate. When a user says "I got a 502 during the deploy", you must say within minutes which hop made it: the client, the load
balancer, or your app, and which timer fired. Almost every such incident is two numbers that disagree (a keep-alive and an idle timeout, a deregistration delay and a
slow request). Today you build the stack, draw its timers, make the load balancer produce a 502, a 503 and a 504 on purpose, and read each one from its access log line.
You also deploy with zero failed requests, and that is the proof that you understand the stop sequence.

Cost: ALB + 2 tasks + 4 public IPv4 addresses is about $0.08 an hour by arithmetic on the [README price table](../README.md) (ALB $0.0252/h, Fargate arm64 0.25 vCPU/0.5 GB $0.0123/h each, $0.005/h per public IPv4; ap-southeast-1
price list). Three hours is about $0.25. Load from your laptop adds little: LCU price $0.008 (the Singapore ALB hourly rate itself is a **check** against the pricing page). Keep `ENABLE_ACCOUNT_B=false` until Day 7: with it true the service layer also builds the partner NLB, task and public IP in B, $0.0425 an hour more (0.0252 + 0.0123 + 0.005).

## Predict first

Write these in a scratch file before you run anything.

1. The ALB idle timeout is 60 s. Your app closes idle connections after 75 s. Another app closes them after 30 s. Which one gives clients a 502, and on which request (the first one on a new connection, or one sent on a reused idle connection)?
2. During a rolling deploy ECS stops an old task. Put these four events in order: SIGTERM reaches the app, the target is deregistered, the deregistration delay (30 s) starts counting, the app finishes its in-flight requests.
3. All registered targets are unhealthy. Do clients get 503? Write why or why not.
4. `/slow?ms=70000` goes through the ALB. Which status does the client get, and after how many seconds?
5. Desired count is 0. Which status does the client get, and what does `target_status_code` hold in the access log?
6. You ramp the stack down to zero requests for 10 minutes. Will the log show lines for those minutes?

## Core concepts

### One request, one timer per hop

```
client ──(client keep-alive 3600 s, ALB side)──> ALB node ──(ALB idle timeout 60 s)──> target 10.x.x.x:8080 (app keep-alive 75 s)
                                                     │                                      │
                          health check every 15 s ───┘   deregistration delay 30 s          └─ SIGTERM -> DRAIN_SECONDS 20 -> stopTimeout 30 s -> SIGKILL
                          (2 passes to healthy, 3 failures to unhealthy)        ECS health-check grace 30 s: no replacement while a new task starts
```

The numbers are this layer's values (`variables.tf`, `alb.tf`). Defaults differ: the ALB idle timeout is 60 s, range 1 to 4000, and the HTTP client keep-alive duration defaults to 3600 s
([ALB attributes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html)). The deregistration delay defaults to 300 s
([ECS draining](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/load-balancer-connection-draining.html)); here it is 30. A task's `stopTimeout` defaults to 30 s and is 2 to 120 s on Fargate
([ECS SDK page](https://docs.aws.amazon.com/sdk-for-kotlin/api/latest/ecs/aws.sdk.kotlin.services.ecs.model/-container-definition/stop-timeout.html)).
Health-check defaults differ between the ELB page and the provider, so the layer sets all five numbers explicitly: teach from the layer, not from either default.

### Keep-alive: the rule

AWS says the application's keep-alive must be longer than the ALB idle timeout. Otherwise a target can close a connection the ALB still believes is open, and the ALB sends the next request into
a closed socket: the client gets a 502 ([ALB attributes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html);
[knowledge centre](https://repost.aws/knowledge-center/elb-alb-troubleshoot-502-errors)). The app's `KEEPALIVE_SECONDS=75` is above 60. It is a race, so it fails rarely and only on idle-then-reused connections: that is why it is hard to find.

### The stop sequence

ECS deregisters the target, the ALB stops sending new requests and keeps existing connections for the deregistration delay, and ECS waits for the target to reach `unused`
([draining](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/load-balancer-connection-draining.html)). Only after that does the task go to stopping and get SIGTERM, then SIGKILL after `stopTimeout`
(order from an [AWS blog](https://aws.amazon.com/blogs/dotnet/deploy-blazor-server-applications-on-amazon-ecs-with-aws-fargate/), consistent with the [containers blog](https://aws.amazon.com/blogs/containers/graceful-shutdowns-with-ecs/)).
If the delay expires while a request is still being handled, the ALB cuts it and the client gets a 502; that is a listed 502 cause
([troubleshooting](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html)). The gap between deregistration and SIGTERM at default settings is not on any page: you measure it today (**check**).
The app on SIGTERM turns `/readyz` to 503, waits `DRAIN_SECONDS`, then shuts down and waits for in-flight requests; `stopTimeout` is the real limit. The service README's rule: `stop_timeout > drain_seconds + longest request`.

### Health checks: what they do and do not do

New targets need one passing check; the healthy threshold applies from unhealthy back to healthy
([ECS page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/load-balancer-healthcheck.html)). The grace period (30 s here, default 0 with a load balancer) stops ECS replacing a task that has not had time to pass
([knowledge centre](https://repost.aws/knowledge-center/elb-ecs-tasks-improperly-replaced)). Unhealthy targets alone do **not** give a 503: when every registered target is unhealthy the load balancer **fails open** and sends to all of them
([health checks](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html)). So a health check is not a way to see client errors; alarm on `UnHealthyHostCount` and on 5xx counts.

### 502, 503, 504: documented causes

| Status | Documented causes | Access log signature |
|---|---|---|
| 502 | target sent a TCP reset or closed with a request outstanding (keep-alive shorter than idle timeout); malformed response; deregistration delay elapsed mid-request | ALB-made: `elb_status_code` 502, `target_status_code` `-`. App-made: both 502 |
| 503 | no registered targets, or all `unused` | `elb_status_code` 503, `target_status_code` `-`, `target:port` `-` |
| 504 | no TCP connection to the target within 10 s; connected but no response before the idle timeout; a network ACL blocking the reply; Content-Length larger than the body | `target_processing_time` -1 (no response before idle timeout); `request_processing_time` -1 (no connection in 10 s) |

Source for all three rows: [ALB troubleshooting](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html) and the
[502](https://repost.aws/knowledge-center/elb-alb-troubleshoot-502-errors), [503](https://repost.aws/knowledge-center/alb-troubleshoot-503-errors), [504](https://repost.aws/knowledge-center/504-error-alb) knowledge-centre pages.
A `-` in `target_status_code` says the load balancer answered without a target response; it holds for 502, 503 and 504 alike, so it separates "ALB-made" from "app-made" but not 502 from 504: the **status code** and the **processing times** do.
Metrics tell the same story: `HTTPCode_ELB_5XX_Count` (and the per-code `HTTPCode_ELB_502_Count` and so on) count errors the ALB made, `HTTPCode_Target_5XX_Count` counts errors your app returned
([CloudWatch metrics](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-cloudwatch-metrics.html)). One more fact for your log reading: `-1` is a sentinel for "this step did not happen".
Which exact status a wrong container port produces depends on three conditions (nothing listening gives a reset and a 502 only if the security group admits the port and no healthy target remains); the layer README lists them as inference. You record what you see.

### Reading the access log by position

The log has 36 documented fields; parse by position and stop at the last documented one, because AWS appends new fields at the end
([access logs](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-access-logs.html)). Files arrive every 5 minutes per node, eventually consistent. `alb-log.sh` parses positions 2, 5, 6 to 10, 13 and 25 for you.

### Rolling deploys

With minimum healthy 100 % and maximum 200 %, new tasks start before old ones stop ([knowledge centre](https://repost.aws/knowledge-center/ecs-deploy-tasks-no-downtime)).
The circuit breaker (on for rolling in this layer) marks a deployment failed after consecutive task failures and rolls back to the last completed deployment; with no earlier completed deployment it cannot roll back
([circuit breaker](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-circuit-breaker.html)).

## AWS guidance

### Recommendations

1. **Make the app's keep-alive longer than the ALB idle timeout** ([ALB attributes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html)).
2. **Handle SIGTERM and set `stopTimeout` long enough that in-flight requests finish before SIGKILL** ([ECS best practices](https://docs.aws.amazon.com/AmazonECS/latest/bestpracticesguide/application.html)).
3. **For zero-downtime rolling deploys use minimum healthy 100 % and maximum 200 %** ([knowledge centre](https://repost.aws/knowledge-center/ecs-deploy-tasks-no-downtime)).
4. **Tune the deregistration delay to your response times**: about 5 s for sub-second responses, never 5 s with long uploads or streams ([ECS draining](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/load-balancer-connection-draining.html)).
5. **Set a health-check grace period longer than your start time** ([ECS troubleshooting](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/troubleshoot-service-load-balancers.html)).
6. **Use the ALB security group as the source in the task security group**, not a CIDR ([same page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/troubleshoot-service-load-balancers.html)).
7. **Tell ALB errors from app errors with the status pair in the logs and the ELB-versus-Target metrics** ([knowledge centre](https://repost.aws/knowledge-center/elb-alb-troubleshoot-502-errors)).

### Use cases

- **A rolling deploy of a web service with no failed requests:** deregistration, draining, SIGTERM and stop timeout must line up ([containers blog](https://aws.amazon.com/blogs/containers/graceful-shutdowns-with-ecs/)).
- **"ALB broke it" or "my app broke it" during an incident:** the status pair in access logs plus ELB and Target metrics ([knowledge centre](https://repost.aws/knowledge-center/504-error-alb)).
- **Keeping an internal ALB reachable while tasks run without NAT:** targets are reached by private IP; the public IP on tasks is for image pulls only ([how ELB works](https://docs.aws.amazon.com/elasticloadbalancing/latest/userguide/how-elastic-load-balancing-works.html)). You use this on Day 6.

### Practice

- Read and reproduce the [502 troubleshooting walk-through](https://repost.aws/knowledge-center/elb-alb-troubleshoot-502-errors) and the [504 walk-through](https://repost.aws/knowledge-center/504-error-alb) against today's stack. No extra cost.
- Read [ECS graceful shutdown with connection draining](https://repost.aws/knowledge-center/ecs-graceful-shutdown-connection-draining-deployments), then compare its advice with your measured gap.
- The AWS [ECS workshop](https://catalog.workshops.aws/ecs-immersion-day) is a JavaScript page whose module list and costs I could not read: **check** it in a browser before you start any module.

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| Did the request reach the ALB, and what did the ALB answer? | access log: `elb_status_code`, times | `./day02/alb-log.sh fetch` then `show` |
| Did a target answer? | `target_status_code`, `target:port` (both `-` when no target answered) | `./day02/alb-log.sh count` |
| Which kind of error is it? | `HTTPCode_ELB_50x_Count` vs `HTTPCode_Target_5XX_Count` | `aws cloudwatch get-metric-statistics` (step 5) |
| Are targets registered and healthy? | `State` and `Reason` per target | `./day02/svc.sh status` |
| What did ECS decide? | service events, deployment rollout state | `./day02/svc.sh events` |
| What did the app log? | app log group `/opslab/app` | `aws logs tail /opslab/app --since 10m --profile opslab-a` |
| When did the stop sequence start? | event time, target `draining`, task stop time | `svc.sh status` in a 5 s loop (step 3) |
| What does the layer set? | variables and resources | `/usr/bin/grep -n "idle_timeout\|deregistration_delay\|interval\|stop_timeout\|grace" layers/service/*.tf` |

## Lab

Full text and fixes: [`labs/day02/README.md`](../labs/day02/README.md). Answers: [`labs/day02/SOLUTION.md`](../labs/day02/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`.
Terraform only through `./up.sh` and `./tf.sh`. A `-var` on a `./tf.sh` call is forgotten on the next call, so every apply below uses the default again unless you repeat it.
Raw `aws` commands in the day files use profile `opslab-a`, Region `ap-southeast-1` and the name `opslab`: replace them if your `lab.env` differs, and add `--region ap-southeast-1` where a line has none.

### Step 1 - build, bring up, first requests (12 min)

```sh
cd aws_devops_sre/operator/labs
./build-push.sh
./up.sh day2
./day02/svc.sh status
URL=$(./day02/svc.sh url)
curl -s $URL/ ; curl -s $URL/readyz
```

`build-push.sh` needs Docker and Day 1's `base`. `up.sh` shows the plan and asks: count the resources and look for replacements before you answer. Expected: version JSON, `ready`, two running tasks, both targets `healthy` (allow 2 to 3 minutes).

### Step 2 - the timers on paper (6 min)

Open `layers/service/alb.tf`, `variables.tf` and `modules/ecs_service/main.tf` and fill your own copy of the diagram above with this layer's real values (idle timeout, health check interval and thresholds, deregistration delay, grace, stop timeout, drain, keep-alive). Which three must stay in what order?

### Step 3 - deploys under load (28 min)

Terminal A (20 requests a second for 8 minutes; k6 runs in Docker and exits 99 if any response is not a 200):

```sh
./day02/k6.sh deploy RATE=20 DURATION=8m
```

Terminal B, 30 seconds later:

```sh
./day02/svc.sh redeploy
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do date -u +%H:%M:%S; ./day02/svc.sh status | sed -n 2,12p; sleep 10; done
./day02/svc.sh wait
```

Write down: seconds from `redeploy` to the new targets `healthy`, to the old targets `draining`, to the old tasks gone. That is your measured gap for the **check** in the concepts. Then one variation, predicting first: one 45-second request every 5 seconds with the delay at 30.

```sh
./day02/k6.sh deploy RATE=20 DURATION=10m SLOW_MS=45000
./day02/svc.sh redeploy
```

Start the redeploy about 30 seconds into the run. Does any request fail? Fetch the log (step 5) and find the failed ones. Two more variations are left for you after the lab if you want them (each costs a run of about 10 minutes): `./tf.sh service apply -var dereg_delay=300` and `-var drain_seconds=0`.

### Step 4 - make the ALB return 503, 504 and 502 (25 min)

Predict each status and log line first. One toggle at a time; restore after each.

```sh
./tf.sh service apply
./day02/svc.sh wait
URL=$(./day02/svc.sh url)
curl -s -o /dev/null -w '%{http_code} after %{time_total}s\n' "$URL/status/502"
curl -s -o /dev/null -w '%{http_code} after %{time_total}s\n' --max-time 90 "$URL/slow?ms=70000"
```

The first is a 502 your **app** returned. The second is the 504: the request outlasts the 60 s idle timeout. Now the 503:

```sh
./day02/svc.sh count 0
./day02/svc.sh wait
curl -s -o /dev/null -w '%{http_code}\n' $URL/
```

And the ALB-made 502 (follow this order or you see 200s: with healthy old tasks still registered clients keep hitting them). The grace period is raised to 300 s for the drill so ECS does not replace the task while you watch (the variable is `grace`):

```sh
./tf.sh service apply -var app_port_override=9090 -var grace=300
./day02/svc.sh wait
./day02/svc.sh count 1
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24; do date -u +%H:%M:%S; curl -s -o /dev/null -w '%{http_code}\n' --max-time 15 $URL/; sleep 10; done
./day02/svc.sh status
./day02/svc.sh events 10
```

The task needs about a minute to start and a few health-check intervals (15 s each) to be marked unhealthy, so expect other statuses first (a 503 while no target is registered or still `initial`) and watch for the change over the four minutes.

Record every status you see and when it changed. Restore (a plain apply returns the port and the grace to their defaults):

```sh
./tf.sh service apply
./day02/svc.sh count 2
./day02/svc.sh wait
```

### Step 5 - read the logs and the metrics (10 min)

Wait 5 to 10 minutes after the last request (the 10 minutes here are for reading; do the wait while you write up step 4), then:

```sh
./day02/alb-log.sh fetch
./day02/alb-log.sh count
./day02/alb-log.sh show '^50[234]$'
ALB_ARN=$(./tf.sh service output -raw alb_arn)
LB=${ALB_ARN#*:loadbalancer/}
aws cloudwatch get-metric-statistics --namespace AWS/ApplicationELB --metric-name HTTPCode_ELB_502_Count --dimensions Name=LoadBalancer,Value=$LB --start-time $(date -u -v-60M +%Y-%m-%dT%H:%M:%SZ) --end-time $(date -u +%Y-%m-%dT%H:%M:%SZ) --period 60 --statistics Sum --profile opslab-a --region ap-southeast-1
```

Fill in this table for your five requests (app 502, 504, 503, ALB 502, one 200): `elb_status_code`, `target_status_code`, `target:port`, the three processing times, and which metric moved. Repeat the query for `HTTPCode_Target_5XX_Count`, `HTTPCode_ELB_503_Count` and `HTTPCode_ELB_504_Count`.

### Step 6 - optional named drill, then restore (see README)

Fault 04 is never chosen by `random` until it is confirmed live. If you have time, run it by number: `bash faults/04.sh inject -y`, send steady traffic with `./day02/k6.sh deploy RATE=1 DURATION=10m`, find it, then `bash faults/04.sh restore`. Do not open the script first. After the restore, `./fault.sh reveal` prints the answer for this one; do not open `faults/SOLUTION.md` yet, its sections for the next step's faults sit beside it.

### Step 7 - blind fault (25 min, no AI)

Make sure the stack is steady (`./day02/svc.sh status`), then in terminal A start traffic and in terminal B inject:

```sh
./day02/k6.sh deploy RATE=2 DURATION=15m
./fault.sh random --days 2-2
```

On every draw, also start one redeploy and wait for it to finish (`./day02/svc.sh redeploy`, then `./day02/svc.sh wait 20`; if it clearly will not finish, stop waiting: that is evidence), and only then, in a third terminal, run `./day02/k6.sh spike` (about 5 minutes 20 seconds against the ALB; load during a redeploy can trip the latency alarm and roll it back).

One thing changed. Diagnose it from evidence with the tools above, fix it with your own commands (or `./fault.sh restore`), then `./fault.sh reveal`. Write down which clue came first and which two commands you wish you had run earlier.

## Exercises

### Exercise 1 — Stop sequence arithmetic

Your longest request takes 25 s. `dereg_delay=30`, `DRAIN_SECONDS=20`, `stop_timeout=30`. Does a request that starts one second before the target is deregistered survive? What is the smallest `stop_timeout` that keeps the rule `stop_timeout > drain_seconds + longest request`? What changes for a 45 s request?

**Hint:** two timers can cut a request: the one at the load balancer and the one at the container. Draw both on one time line starting at deregistration.

**Solution sketch:** the request ends at 25 s, inside the 30 s delay, so the load balancer does not cut it; the container rule needs more than 20 + 25 = 45 s, so `stop_timeout` of at least 46 (limit 120). A 45 s request needs a delay above its remaining time and a `stop_timeout` of at least 66; measure in step 3 instead of trusting the order of events (the gap to SIGTERM is a check).

### Exercise 2 — Name the hop from three log lines

Your teammate pastes three access-log lines. A: `elb_status_code 502, target_status_code 502`. B: `503, -, target:port -`. C: `504, -, target_processing_time -1`. For each, name the hop that made the status, the metric that moved, and the first thing you would run.

**Hint:** the target status is `-` when no target answered; the status code and the sentinel times tell you what the load balancer was waiting for.

**Solution sketch:** A is app-made (`HTTPCode_Target_5XX_Count`; read the app log group). B: no registered or usable targets (`HTTPCode_ELB_503_Count`; `svc.sh status`). C: connected but no response before the idle timeout (`HTTPCode_ELB_504_Count`, `TargetResponseTime` near 60; find the slow route). Check your answers against your step 5 table.

### Exercise 3 — Choose the deregistration delay

AWS suggests 5 s for sub-second responses and warns against it for long-lived requests. For this app (`/` is fast, `/slow` can be up to 120 s by design) pick a delay, a `stop_timeout` and a drain, and write which request types each protects. State what it costs: how long does a deploy take?

**Hint:** a longer delay lengthens every deploy by up to that much; a shorter one cuts any request still running.

**Solution sketch:** pick the delay from the longest request you promise to finish (not from the slowest the app allows), keep the container timer above drain + that request, and say plainly which route you refuse to protect. Measure the deploy time difference between 30 and 300 in step 3 and quote it.

### Exercise 4 — Count what failed, from the log

Using `alb-log.sh show` and `awk`, print how many requests had `target_processing_time` of `-1` and how many had an ALB status of 5xx with a target status other than `-`. Why must you count unique requests, not log lines, when a client retries?

**Hint:** the `show` output is tab separated; field 5 holds `request/target/response` seconds joined by `/`.

**Solution sketch:** `./day02/alb-log.sh show | awk -F '\t' '$5 ~ /^[^/]*\/-1\// {n++} END {print n+0}'` for the first; filter field 2 against `^5` and field 3 against `[0-9]` for the second. A retry writes a second line for one user action. The trace id (field 18) is new for every request unless the client sends one, so it cannot group retries; the client address plus the request line inside a short time window is only an approximation. Say how you would add a client-supplied request id to the evidence.

## Anti-patterns

- **Reading the load balancer's 503 as "targets unhealthy".** Unhealthy-only fails open; a 503 means none registered or all unused.
- **Lowering the idle timeout to "fix" a 504 you have not located.** Find the slow route first; raise the timeout only for work that is truly long.
- **Setting `stop_timeout` below drain plus your longest request.** SIGKILL then cuts requests the load balancer already handed over.
- **Using `/healthz` that always answers 200 as the target group check.** It cannot see readiness; this layer checks `/readyz`.
- **Opening the task security group to `0.0.0.0/0` to test.** Allow the ALB security group only.
- **Testing a rolling deploy with one request at a time.** The race needs sustained load and idle connections.
- **Judging a deploy by the console's green tick.** Count failed requests from the client side and from the log.
- **Changing two timers between two runs.** One change, then the same test.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe, get and list calls:

```sh
aws elbv2 describe-load-balancers --query 'LoadBalancers[].[LoadBalancerName,Scheme,Type]' --profile WORK_PROFILE
aws elbv2 describe-load-balancer-attributes --load-balancer-arn ALB_ARN --query 'Attributes[?Key==`idle_timeout.timeout_seconds`]' --profile WORK_PROFILE
aws elbv2 describe-target-group-attributes --target-group-arn TG_ARN --query 'Attributes[?Key==`deregistration_delay.timeout_seconds`]' --profile WORK_PROFILE
aws elbv2 describe-target-groups --target-group-arns TG_ARN --query 'TargetGroups[].HealthCheck' --profile WORK_PROFILE
aws ecs describe-task-definition --task-definition FAMILY --query 'taskDefinition.containerDefinitions[].[name,stopTimeout]' --profile WORK_PROFILE
aws ecs describe-services --cluster CLUSTER --services SERVICE --query 'services[0].[healthCheckGracePeriodSeconds,deploymentConfiguration]' --profile WORK_PROFILE
```

Questions: is the app's keep-alive above the idle timeout? Is the delay longer than your slowest legitimate request? Is `stopTimeout` still the default 30 (`None` or null in the output means the default)? Do not run the lab scripts there.

## With / without AI

- **Without AI:** the predictions, the timers diagram, naming the hop in step 5, the blind fault's first 20 minutes.
- **With AI, after your own attempt:** ask for a second reading of your log table, for the awk in Exercise 4, or to look up a CLI flag through the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)). Paste the evidence, not the question "why 502".

## Done when

- [ ] `./up.sh day2` applied the service layer, and you said what each part of its plan was.
- [ ] A deploy under 20 requests a second ended with `not 200: 0`, or you found which timer made it fail.
- [ ] You recorded the measured time from `redeploy` to old-task gone (the gap that was a check).
- [ ] You produced a 503, a 504, an ALB-made 502 and an app-made 502, and each row of your table has `elb_status_code`, `target_status_code`, times and the metric that moved.
- [ ] You recorded what the wrong container port gave you (502, 504, 503 or 200) and why, since the README's table is inference.
- [ ] You found the blind change from evidence, fixed it, revealed it, and wrote down the first clue.
- [ ] `./day02/svc.sh count 2` is back and `app_port_override` is the default again.
- [ ] Your Day 2 predictions are compared with reality (one sentence on the largest miss).

## Spaced review

Fifteen minutes at the start of the day, closed notes. Answer on paper first, then check [`../RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Day 1 section).
Day 1: for a role in another account, name the two statements that must both exist and where each lives. Then `AssumeRole` fails: name your first three checks in order. Then: which symbol in a plan means replace, and what does `use_lockfile` write next to the state?
Mark each answer right, partly right or missed; a miss means repeat that day's Predict-first, not the whole lab. Tomorrow's review adds today's +3 prompt.

## Teardown

Today's extra settings are only the `-var` flags you passed (they are forgotten) and files under `labs/out/`. The stack comes down with `./down.sh`; `base` stays. Steps and order: [`labs/day02/teardown.md`](../labs/day02/teardown.md).
Next: [Day 3](day03.md). Day 3 needs the same service layer, so you may leave it up if you continue within the hour and accept about $0.08 an hour.
