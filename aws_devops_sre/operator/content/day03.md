# Day 3 — Scaling + safe deploy

Time: 180 minutes (limit 180), counted below. The optional extras at the end of the lab are outside it.

| Block | Min |
|---|---|
| Spaced review (Day 2, Day 1) | 15 |
| Concepts (this file) | 35 |
| Lab steps 1 to 6 (setup 3, CPU ramp 15, request ramp 15, decision 3, blue/green switch 10, rollback drill 24) | 70 |
| Exercises (on paper) | 10 |
| Step 7, back to rolling and steady | 10 |
| Blind fault (step 8) | 25 |
| Self-check | 15 |

Account B is not needed. You need the Day 2 helpers (`labs/day02/svc.sh`, `k6.sh`), Docker running, and the `service` layer from `./up.sh day3`. Every deployment on Day 3 also waits for a bake (rolling deployments with alarms stay IN_PROGRESS for a while: the page says "less than 5 minutes" and contradicts itself on whether you can set it, **check**), so each `svc.sh wait` can take several minutes.

## Why this matters

Two questions decide whether production survives a busy hour and a bad release. How fast does capacity arrive, and on which signal? And when a release is bad, how many seconds
does it take to get the old one back, and do users see it? Today you compare two live scaling policies on one identical load profile and write a decision (the 20-second variant is read about and optional), then deploy with the
native ECS blue/green strategy, roll a bad release back on purpose, and leave blue live. The delivery track did blue/green with CodeDeploy; here ECS does it itself, and the operator rules around it are different.

Cost: the ALB and the 2 to 6 Fargate tasks are about $0.08 an hour at 2 tasks and about $0.14 an hour at 6 (ALB $0.0252/h, task $0.0123/h, public IPv4 $0.005/h each, ap-southeast-1 README price table). Blue/green runs both
revisions at once, so tasks double while a deployment bakes. 20-second metrics "are billed as CloudWatch high-resolution metrics" ([containers blog](https://aws.amazon.com/blogs/containers/deep-dive-auto-scaling-response-times-on-amazon-ecs/)),
"subject to standard CloudWatch charges" ([announcement](https://aws.amazon.com/about-aws/whats-new/2026/06/amazon-ecs-faster-autoscaling/)); the rate is a **check** on the CloudWatch pricing page. Budget about $0.60 for the day.

## Predict first

Write these in a scratch file before you run anything.

1. You hold 8 requests a second, each burning for 300 ms, on 2 tasks of 0.25 vCPU. Does one task show 100 %, or less? Write the number you expect and the reason (the model is below).
2. A policy tracks request count per target at 100 per minute. For the same 8 requests a second, how many tasks does it want, with a maximum of 6? Does it end with the same count as the CPU policy?
3. Load stops. How quickly do tasks leave: as fast as they came, or slower? Why would AWS design it that way?
4. A deployment is running and load drops. Does ECS scale in?
5. Native blue/green: where do you send a request to see the new version before users do? What stops the old tasks, and when?
6. You switch `deployment_strategy` back to ROLLING right after a successful blue/green. Which target group holds the live tasks, and what happens to clients?

## Core concepts

### Target tracking in one paragraph

You pick a metric and a target value; Application Auto Scaling creates and manages the CloudWatch alarms and keeps the metric near the target. Do not edit those alarms
([overview](https://docs.aws.amazon.com/autoscaling/application/userguide/target-tracking-scaling-policy-overview.html)). Pick a metric that moves inversely and proportionally to capacity: double the tasks, halve the metric
([target tracking](https://docs.aws.amazon.com/autoscaling/application/userguide/application-auto-scaling-target-tracking.html)). Scale-out is quick and proportional; scale-in is conservative: it does not remove a task if the metric would jump back above target,
and acts only when the metric is well below it (usually more than 10 % lower) ([overview](https://docs.aws.amazon.com/autoscaling/application/userguide/target-tracking-scaling-policy-overview.html)).
With no data (no running tasks, a metric that does not exist yet) it neither scales out nor in ([ECS target tracking](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-autoscaling-targettracking.html)).
Cooldowns: after a scale-out, no further scale-out of the same size until the cooldown ends; the layer sets 60 s out and 120 s in (the AWS default for an ECS service is 300 s).

### Three signals, three behaviours

| Policy (`scaling_mode`) | Metric | Resolution | Target in this layer | Note |
|---|---|---|---|---|
| `cpu` | `ECSServiceAverageCPUUtilization` | 60 s | 50 % | moves only if CPU is the bottleneck |
| `requests` | `ALBRequestCountPerTarget` | 60 s | 100 requests per target per minute | follows traffic even when CPU is idle; documented unsupported with blue/green |
| `cpu_highres` (optional extra A) | `ECSServiceAverageCPUUtilizationHighResolution` | 20 s | 50 % | opt-in per service (below) |

ECS publishes `CPUUtilization` and `MemoryUtilization` every 60 s; 20 s is opt-in ([faster scaling](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/target-tracking-faster-auto-scaling.html)).
The request-count policy needs a `resource_label` (ALB plus target group) and is not supported for the blue/green deployment type ([ECS target tracking](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-autoscaling-targettracking.html)); whether this holds for linear and canary is a **check**, and the layer makes `requests` plus BLUE_GREEN a plan-time error.
The step policy (`scaling_mode=step`) uses alarms you own. AWS says to prefer target tracking and to avoid mixing the two, because a step scale-in can run before target tracking is ready and cause oscillation
([overview](https://docs.aws.amazon.com/autoscaling/application/userguide/target-tracking-scaling-policy-overview.html)).

### Your own arithmetic (a model, not a measurement)

A 0.25 vCPU Fargate task has a hard CPU limit. My model of it (unmeasured on Fargate, **check** on your first run): the limit is a quota of 25 ms of CPU per 100 ms period. `/burn?ms=300` loops until 300 ms of wall clock have passed, so it is
running for 3 periods, and in each period in which at least one request is running the quota is used up. If requests arrive at random, the share of periods that are busy is about 1 - e^(-c), where c = (requests per second per task) x 0.3 s.
Task CPU % is about that share. Eight requests a second on 2 tasks is c = 1.2, about 70 %. Expect roughly 70 to 100 % CPU at 2 tasks (model, unmeasured), so the first scale-out should add 1 or 2 tasks (to 3 or 4). After that the end can be anywhere from 3 to 6 tasks,
depending on pacing (k6 spaces requests regularly; the formula assumes random arrivals), on how the requests are routed across tasks, and on how many scale-out steps fit before the hold ends. Target tracking rounds up. The request policy is plain arithmetic: 8 / (100 / 60) = 4.8, so 5 tasks.
No ordering between the two policies is claimed. What you record is the answer; the reasoning is what gets checked, not a number to memorise.
Timing is an estimate (arithmetic on the ramp profile): the ramp climbs from 1 to 8 requests a second between 0:30 and 2:30, and 2 tasks reach 50 % CPU at about 4.62 requests a second in this model, which happens near 1 minute 32 s. AWS's 363-second first-trigger figure (60-second metrics, a different test)
would then put the first scale-out near 7 minutes 35 s; the hold lasts until 10 minutes 30 s, so about one scale-out step fits. In step 2 `./day03/scaling.sh watch cpu` prints CPU % next to the task count; write the CPU you see at 2 tasks and compare with 70 to 100 %.
If the numbers differ a lot, fix the model in your notes (that is the exercise). Note also that `/burn` stops at the wall clock, so latency barely rises when CPU saturates: p95 is a weak signal here, and the table below leans on scale-out timing and CPU instead.

### 20-second metrics: two steps, one by CLI (cited; run it as an optional extra)

Provider 6.74.0 has no argument for the monitoring resolution (an `aws_ecs_service` with a `monitoring` block fails validation), so the lab turns it on with the CLI (`update-service --monitoring`). Changing monitoring starts a deployment; the high-resolution metric
is not available until that deployment succeeds and all tasks emit at 20 s; it is not supported with the `CODE_DEPLOY` or `EXTERNAL` controllers ([faster scaling](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/target-tracking-faster-auto-scaling.html)).
Only then does the layer create the policy (`scaling_mode=cpu_highres`). Open items: the CLI version that knows `--monitoring`, whether it works with the native blue/green strategies, and the rate are **checks**.
What AWS published: in the benchmark that came with the launch announcement, the time to trigger a scale-out fell from 363 s to 86 s and the total time to scale and provision new tasks from 386 s to 109 s ([announcement](https://aws.amazon.com/about-aws/whats-new/2026/06/amazon-ecs-faster-autoscaling/)).
The containers blog describes that same 386 s to 109 s as the time from the trigger to the new tasks; the two AWS pages disagree on where the clock starts, so do not add it to 363 s (**check**).
The containers blog adds a different test (Fargate, 1 vCPU x86 tasks, us-west-2, CPU target 60 %, 1 to 128 tasks, k6, medians of 24 runs) whose result is time spent breaching an SLA: for a gradual ramp 2,013 s fell to 633 s
([containers blog](https://aws.amazon.com/blogs/containers/deep-dive-auto-scaling-response-times-on-amazon-ecs/)). Both are shapes, not your numbers; the first one says why a 60-second policy needs a long hold in this lab (a first scale-out can take about 6 minutes).

### Timers during a scale-out

Metric period (60 or 20 s) -> alarm evaluation inside the managed alarm (how many datapoints: **check**, not on the pages read) -> scale-out cooldown -> task start (image pull on Fargate) -> ALB admission (one passing check, then 30 s grace) -> traffic.
Application Auto Scaling turns **scale-in off while an ECS deployment is running**; scale-out continues ([service auto scaling](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-auto-scaling.html)). Terraform must not own the count: the service ignores `desired_count` after creation.

### Native ECS blue/green

The ECS deployment controller itself runs it. Stages: scale up green and wait for its health checks, optional test traffic, production traffic shift (all at once for blue/green, in steps for linear and canary), bake time, terminate blue
([timeline](https://docs.aws.amazon.com/help-panel/AmazonECS/latest/console/hp-blue-green-timeline.html)). Each stage can last 24 hours, then the deployment fails and rolls back
([how it works](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/blue-green-deployment-how-it-works.html)). ECS shifts traffic by rewriting the weights of a listener rule that forwards to two target groups; the layer therefore ignores changes to the rule's action.
Test traffic uses an optional test rule: here a second listener on port 9001, open to your IP, that forwards to the green group. Both target groups must be on the production or test rules, or the deployment rolls back with an "invalid networking configuration" message
([migration page](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/migrate-code-deploy-to-ecs-blue-green.html)). ECS needs an infrastructure role (trust `ecs.amazonaws.com`, managed policy `AmazonECSInfrastructureRolePolicyForLoadBalancers`); do not change it during a deployment
([role](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/AmazonECSInfrastructureRolePolicyForLoadBalancers.html)).

### Rolling back

Triggers: a stage fails or times out, a lifecycle hook fails, a deployment alarm enters ALARM, or you stop it. Blue is kept through the bake time, so a rollback needs no new tasks; after the bake time blue is terminated (the "only inside the bake window" part is from a third-party article: **check** in the lab)
([timeline](https://docs.aws.amazon.com/help-panel/AmazonECS/latest/console/hp-blue-green-timeline.html); [stop](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/stop-service-deployment.html)).
Manual: `aws ecs stop-service-deployment --service-deployment-arn ARN --stop-type ROLLBACK`; it works from PENDING or IN_PROGRESS even if the service had no rollback configured. If an alarm is **already** in ALARM when a deployment starts, ECS ignores the alarm configuration for that deployment
([alarms](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-alarm-failure.html)): look at the alarms first. Alarm rollback with native blue/green is stated by the failure-detection and how-it-works pages; another page says alarms are for the rolling controller only (**check** live).

### Rules of this stack

- **Production rule:** the production rule must be blue 100 / green 0 before you leave blue/green for ROLLING, or replace the ALB. After a finished blue/green, green may be live; `./layers/service/check-live-blue.sh` (read-only) tells you, and `./up.sh dayN` runs it for you.
- **Circuit breaker:** the circuit breaker is **off** for blue/green (AWS pages disagree whether it applies). Safety there is the two deployment alarms (`target-5xx`, `p95-latency`) and a manual `stop-service-deployment`. A green that never turns healthy is not seen by those alarms; it waits in its stage.
- **Scaling mode:** the day table sets `scaling_mode=none` on Day 3. You switch policies with `-var scaling_mode=...` or persistent lines in `labs/out/service.local.tfvars`.

### Contrast with the delivery track (CodeDeploy)

| | Delivery track ([Day 3](../../content/day03.md)) | This track |
|---|---|---|
| Who runs it | CodeDeploy registers a new task set of the same service and shifts traffic | the ECS deployment controller itself |
| Deployment controller | `CODE_DEPLOY` (the lab's `ecs.tf`) | `ECS` (`deployment_controller` in the service module) |
| Circuit breaker | none: CodeDeploy has no breaker | on for ROLLING, off for blue/green here |
| Gate on a bad release | green health check, `DEPLOYMENT_FAILURE` and alarm auto-rollback | stage failure, deployment alarms, `stop-service-deployment` |
| 20-second metrics | not supported with the `CODE_DEPLOY` controller | supported on `ECS`; native blue/green is a **check** |
| Listener setup | two target groups behind one listener | one listener, a production rule with both groups, an optional test rule |

Sources: [migration guide](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/migrate-codedeploy-to-ecs-bluegreen.html), [containers blog](https://aws.amazon.com/blogs/containers/migrating-from-aws-codedeploy-to-amazon-ecs-for-blue-green-deployments/). Your CodeDeploy lab keeps working unchanged.

## AWS guidance

### Recommendations

1. **Prefer target tracking on CPU or request count per target** over step scaling ([service auto scaling](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-auto-scaling.html)).
2. **Set the target as high as you can with a buffer for spikes** ([overview](https://docs.aws.amazon.com/autoscaling/application/userguide/target-tracking-scaling-policy-overview.html)).
3. **Do not create, edit or delete the alarms that target tracking manages** ([ECS target tracking](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-autoscaling-targettracking.html)).
4. **For spiky load use 20-second metrics; for predictable peaks add scheduled actions** ([containers blog](https://aws.amazon.com/blogs/containers/deep-dive-auto-scaling-response-times-on-amazon-ecs/)).
5. **Use blue/green where instant rollback matters, and plan capacity for two revisions at once** ([blue/green deployments](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-type-blue-green.html)).
6. **Alarm on `HTTPCode_Target_5XX_Count`, `TargetResponseTime` and `UnHealthyHostCount` for automatic rollback, and size the bake time to cover health-check intervals and alarm evaluation** ([gradual deployments](https://aws.amazon.com/blogs/containers/gradual-deployments-in-amazon-ecs-with-linear-and-canary-strategies/)).
7. **Test rollback before you rely on it, and make sure the app can run two revisions at once** ([implementation guide](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/blue-green-deployment-implementation.html)).

### Use cases

- **A spiky API that must meet an SLA:** 20-second metrics and shorter cooldowns, measured against 60 s on the same load ([containers blog](https://aws.amazon.com/blogs/containers/deep-dive-auto-scaling-response-times-on-amazon-ecs/)).
- **A critical release (database-adjacent change, major version):** blue/green with test traffic first, then one shift, blue kept through the bake ([gradual deployments](https://aws.amazon.com/blogs/containers/gradual-deployments-in-amazon-ecs-with-linear-and-canary-strategies/)).
- **Replacing CodeDeploy blue/green on an existing ALB:** the same listener carries production and test rules, no second listener needed ([migration blog](https://aws.amazon.com/blogs/containers/migrating-from-aws-codedeploy-to-amazon-ecs-for-blue-green-deployments/)).

### Practice

- AWS tutorial: [create an ECS blue/green deployment](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deploy-blue-green-service.html), then compare each step with this layer's resources. It builds its own stack: price it before you start (about this layer's hourly cost, **check**).
- AWS tutorial: [stopping service deployments](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/stop-service-deployment.html); the lab's rollback uses the same call.
- Reading only: [lifecycle hooks with Lambda](https://aws.amazon.com/blogs/containers/extending-deployment-pipelines-with-amazon-ecs-blue-green-deployments-and-lifecycle-hooks/); there is no Lambda in this track.

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| Did capacity change, and when? | desired and running counts over time | `./day03/scaling.sh watch LABEL` |
| Which policy made the change? | scaling activity `Cause` | `./day03/scaling.sh activity 10` |
| What CPU does the metric show? | `AWS/ECS` `CPUUtilization`, period 60 (or 20 when high-resolution) | `./day03/scaling.sh sample` |
| Is 20-second monitoring on? (optional extra A) | `monitoring` field of the latest service revision | `./day03/scaling.sh highres check` |
| Did users see failures during the run? | k6 result block, ALB 5xx metrics | `./day02/k6.sh ramp`, `./day02/alb-log.sh count` |
| Where is traffic right now? | production rule weights, target health of both groups | `./day03/bluegreen.sh status` |
| What version answers on 80 and on 9001, second by second? | version JSON | `./day03/bluegreen.sh poll 2 150` |
| Is it safe to start a deployment? | the two deployment alarms are OK | `./day03/bluegreen.sh status` |
| Is blue live? | rule is blue 100, no deployment in flight | `./layers/service/check-live-blue.sh` |

## Lab

Full text and fixes: [`labs/day03/README.md`](../labs/day03/README.md). Answers: [`labs/day03/SOLUTION.md`](../labs/day03/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`; Terraform only through `./up.sh` and `./tf.sh`.
`./tf.sh service apply -var scaling_mode=cpu` replaces the previous policy; the `-var` is forgotten on the next call, so a later plain apply goes back to `none` and removes the policy (the scalable target goes too).

### Step 1 - up, and the decision template (3 min)

```sh
cd aws_devops_sre/operator/labs
./up.sh day3
./day02/svc.sh status
```

Copy this template to a scratch file. You fill one row per policy.

| Policy | Target | Minutes to first scale-out | Tasks at peak | CPU % at 2 tasks and at peak | Failed % | Notes |
|---|---|---|---|---|---|---|
| cpu | 50 % | | | | | |
| requests | 100 per target per minute | | | | | |
| cpu_highres (optional) | 50 % | | | | | |

Decision (one paragraph): which policy for this app, under what condition you would choose another, and what you would measure next.

### Step 2 - the CPU policy on the ramp (15 min)

```sh
./tf.sh service apply -var scaling_mode=cpu
./day02/svc.sh wait
./day02/k6.sh ramp
```

The ramp takes 12 minutes (8 of them at 8 requests a second, which by the estimate above leaves room for about one scale-out step on the 60-second CPU metric). In a second terminal start `./day03/scaling.sh watch cpu` before it; it appends a line every 20 s to `labs/out/day03/cpu.tsv`.
Write the CPU % you see at 2 tasks while the ramp holds (expect roughly 70 to 100 %; a model, unmeasured). After the ramp:

```sh
./day03/scaling.sh activity 10
./day02/svc.sh count 2
```

Fill the row. Reset to 2 tasks with `count 2` (scale-in on its own is slow), then confirm it holds before the next policy: `./day02/svc.sh wait`, then `./day03/scaling.sh sample` twice a minute apart must both show desired 2 and running 2.

### Step 3 - the request-count policy, same ramp (15 min)

```sh
./tf.sh service apply -var scaling_mode=requests
./day02/svc.sh wait
./day02/k6.sh ramp
```

Start only when `sample` shows desired 2 and running 2. Watch with `./day03/scaling.sh watch requests`, fill the row, reset with `count 2` and confirm as above.

### Step 4 - the decision (3 min)

Write the decision paragraph from your two rows. The third row is the cited 20-second result above unless you do optional extra A.

### Step 5 - blue/green: switch it on (10 min)

This apply moves the strategy and adds the test listener rule in one call. The service's load balancer settings change, and ECS starts a deployment when they do
([UpdateService](https://docs.aws.amazon.com/AmazonECS/latest/APIReference/API_UpdateService.html); whether a strategy change alone also deploys is a **check**). So it is a real blue/green deployment of the image you already run, not a quiet configuration change.
Use a 1-minute bake for the deployments that only reposition blue and green:

```sh
mkdir -p out
cat > out/service.local.tfvars <<'EOT'
scaling_mode = "cpu"
deployment_strategy = "BLUE_GREEN"
bake_minutes = 1
EOT
./tf.sh service plan
```

Read the plan (strategy, test listener 9001 and its rule, the SG rule, the service update). Apply with `./tf.sh service apply`, then `./day02/svc.sh wait 20` (a deployment with a 1-minute bake). If AWS rejects the combined change (**check**), run `./day02/svc.sh redeploy`, wait, and apply again.
Then `./day03/bluegreen.sh status`: the production rule is probably green 100 / blue 0 now, because the finished deployment made green live (inference; write what you see). Also run `./tf.sh service plan -var scaling_mode=requests`: it must fail at plan time with the BLUE_GREEN message; write it down.

### Step 6 - get blue live, deploy v2, roll it back (24 min)

Blue must be live before you start, or the rollback returns you to green and the next `up.sh` refuses. A deployment from the state "green live" goes the other way round, so one more deployment brings blue back:

```sh
./layers/service/check-live-blue.sh
```

If it refuses because green is live, run `./day02/svc.sh redeploy`, `./day02/svc.sh wait 20`, and the check again (once or twice). Then record the running tag and build a new, never-used one (ECR tags are immutable, so use a suffix):

`OLD` and `NEW` exist in this one terminal only. `./build-push.sh` overwrites `out/image_tag` with the new tag, so `cat out/image_tag` gives the old tag only before the build: write both tags down, or keep using this terminal.

```sh
OLD=$(cat out/image_tag); echo $OLD
NEW=d3-v2-$(date +%H%M)
./build-push.sh $NEW
./day03/bluegreen.sh status
```

`status` must end with `SAFE TO DEPLOY: yes` (both deployment alarms OK, nothing in flight). Terminal A load, terminal B the deployment with a 10-minute bake, terminal A or C the poll (there is no manual gate: no lifecycle hook is configured, so the test shift and the production shift follow each other within seconds, and 20-second polling can miss the window):

```sh
./day02/k6.sh deploy RATE=10 DURATION=14m
./tf.sh service apply -var bake_minutes=10
./day03/bluegreen.sh poll 2 150
```

The poll prints the version that port 80 and port 9001 answer every 2 seconds. Write when each changed and what k6 saw. Once production answers the new version and the bake is running:

Before you stop it, check the revision you are going back to. The service layer keeps old task definition revisions (`skip_destroy`), so the old one should be `ACTIVE`; AWS says an `INACTIVE` one cannot run new tasks and a service cannot be updated to reference it ([DeregisterTaskDefinition](https://docs.aws.amazon.com/AmazonECS/latest/APIReference/API_DeregisterTaskDefinition.html)).
`./day02/svc.sh status` names the task definition of each deployment (`opslab-app:N`); then `aws ecs describe-task-definition --task-definition opslab-app:N --query taskDefinition.status --profile opslab-a --region ap-southeast-1` for the OLD revision. If it says `INACTIVE`, recover first as below.
Otherwise:

```sh
./day03/bluegreen.sh rollback
./day02/svc.sh wait 20
./day03/bluegreen.sh status
./layers/service/check-live-blue.sh
```

Wait for the rollback to finish before the check: `check-live-blue.sh` refuses while a deployment is still in flight, and `status` shows `ROLLBACK_IN_PROGRESS` until it ends.
Terraform's state now says `$NEW` but ECS rolled back outside it. Put the old tag back so the next apply returns to what runs: `echo $OLD > out/image_tag`. The next plan will still propose changes (a task definition revision and a deployment): expected (**check** what it shows).
Recovery (old revision `INACTIVE`, or the rollback did not complete): `echo $OLD > out/image_tag`, `./tf.sh service apply` (it registers a new revision with the old image and deploys it), `./day02/svc.sh wait 20`, then `./layers/service/check-live-blue.sh`; if green is live, run `./day02/svc.sh redeploy` and `wait 20` first, until the check passes.
Optional 6d (outside the budget): with the alarms OK, `./day02/svc.sh redeploy`, and after the shift `./day03/bluegreen.sh bad-traffic 5` (15 requests a minute to `/status/500` on the test listener). The alarm needs two one-minute periods above 10. Does ECS roll back on its own (**check**)? If not, `rollback` by hand. Wait for the rollback and leave blue live again (`svc.sh wait 20`, `check-live-blue.sh`).

### Step 7 - back to rolling, blue live (10 min)

```sh
echo 'scaling_mode = "cpu"' > out/service.local.tfvars
cat out/image_tag
./up.sh day3
./day02/svc.sh wait 20
./layers/service/check-live-blue.sh
```

`up.sh` runs the blue-first guard before it applies, then moves the service back to a rolling strategy with the old tag. The day ends with blue live, the CPU policy on, and the day table's state, so `./up.sh day4` is not refused.

### Step 8 - blind fault (25 min, no AI)

```sh
./day02/k6.sh deploy RATE=2 DURATION=15m
./fault.sh random --days 3-3
```

On every draw, also start one redeploy and wait for it to finish (`./day02/svc.sh redeploy`, then `./day02/svc.sh wait 20`; if it clearly will not finish, stop waiting: that is evidence), and only then, in a third terminal, run `./day02/k6.sh spike` (about 5 minutes 20 seconds against the ALB; load during a redeploy can trip the latency alarm and roll it back).

Run the k6 line in the first terminal and the inject in the second. One thing changed. Diagnose it from evidence, fix it with your own commands (or `./fault.sh restore`), then `./fault.sh reveal`. Write which clue came first.
When you are done, delete the scaling line so later days start from the day table: `rm -f out/service.local.tfvars`. A later day that needs scaling says so and asks you to switch it on itself.

### Optional extras (outside the 180 minutes)

- **A, the 20-second policy (about 20 min):** `./day03/scaling.sh highres on`, `./day02/svc.sh wait`, `./day03/scaling.sh highres check`, `./tf.sh service apply -var scaling_mode=cpu_highres`, `./day02/k6.sh ramp`, then fill the third row. Does the apply accept the type (**check**)? Read the CPU series at 20 s:

```sh
aws cloudwatch get-metric-statistics --namespace AWS/ECS --metric-name CPUUtilization --dimensions Name=ClusterName,Value=opslab Name=ServiceName,Value=opslab-app --start-time $(date -u -v-15M +%Y-%m-%dT%H:%M:%SZ) --end-time $(date -u +%Y-%m-%dT%H:%M:%SZ) --period 20 --statistics Average --profile opslab-a --region ap-southeast-1
```

- **B, the spike:** `./day02/k6.sh spike` once per policy, to see when 20 s would matter.

## Exercises

### Exercise 1 — Predict, measure, explain the gap

Before step 2, write for 8 requests a second at 300 ms each: the CPU % you expect at 2 tasks, the task count you expect after the first scale-out, and the count the request policy wants (arithmetic). After the runs, write what you measured and explain each gap with a named cause.

**Hint:** the named causes are the quota model (25 ms per 100 ms), regular k6 pacing against random-arrival maths, uneven routing across tasks, rounding up in target tracking, cooldowns, and how many steps fit in the hold.

**Solution sketch:** expected roughly 70 to 100 % at 2 tasks, a first step to 3 or 4, and 5 for the request policy (8 / 1.67 = 4.8). Your numbers decide: if CPU at 2 tasks was far outside 70 to 100 %, say which cause moves it and by how much (check); the end can be anywhere from 3 to 6 tasks and is not an error either way.

### Exercise 2 — A load that does not use CPU

Predict on paper: with `./day02/k6.sh ramp KIND=slow BURN_MS=1000` (sleeping one-second requests) what does the CPU policy do and what does the request policy do, and which one does a service with slow downstream calls need? Each run takes 12 minutes, so run it only if you have time.

**Hint:** sleeping requests hold connections, not CPU; compare what `watch` would show for CPU.

**Solution sketch:** the CPU policy sees almost no CPU and does not scale; the request policy sees the same request rate as before and scales. A downstream-bound service needs a signal that tracks load (requests per target, or a custom metric): this is the "scaling on CPU when the bottleneck is elsewhere" mistake.

### Exercise 3 — Choose the bake time

Your deployment alarms use 60 s periods and 2 evaluation periods; ALB health checks run every 15 s with 2 passes needed. Write the smallest bake time you would accept for this app, and what you give up by choosing 30 minutes instead.

**Hint:** the bake must outlast the time an alarm needs to notice a bad release, plus slack for the first traffic.

**Solution sketch:** at least about 2 to 3 minutes just for the alarm to see two bad periods, so 5 to 10 minutes is a sane floor; a longer bake keeps both revisions running (double task cost) and delays blue's cleanup. Rollback after the bake means deploying the previous image tag as a new deployment, which takes a full cycle.

### Exercise 4 — Leaving blue/green

You finished a successful blue/green and set the strategy back to ROLLING. List what you check before applying, what the production rule may hold, and what clients would see if you skip the check.

**Hint:** rolling registers tasks in the blue target group only; read the rule weights.

**Solution sketch:** run `./layers/service/check-live-blue.sh`; after a finished shift the rule may be green 100 / blue 0 while ROLLING registers in blue, so expect a 503 (inference). Run one more blue/green deployment until blue is live, with no deployment running, then change the strategy. `up.sh` runs the same check before it applies.

## Anti-patterns

- **Scaling on CPU for a service that waits on a downstream.** CPU stays flat while latency climbs.
- **Comparing two policies on two different load profiles.** Same ramp, same start state, one change.
- **Editing the target-tracking alarms.** AWS manages them; change the policy.
- **Mixing step scaling and target tracking without disabling scale-in on one.** They fight.
- **Letting Terraform own `desired_count` next to autoscaling.** Every apply resets the count.
- **Starting a deployment with an alarm already in ALARM.** ECS ignores alarms for it, so a bad release is not rolled back.
- **Treating the bake time as a free parameter.** Shorter than your alarms need, or it doubles your cost for nothing.
- **Assuming a manual gate between test and production traffic.** Without a lifecycle hook there is none.
- **Switching back to ROLLING without checking which target group is live.**
- **Trusting the console's "deployed" for a new revision.** Ask the test listener, then the weights.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe, get and list calls:

```sh
aws application-autoscaling describe-scalable-targets --service-namespace ecs --profile WORK_PROFILE
aws application-autoscaling describe-scaling-policies --service-namespace ecs --profile WORK_PROFILE
aws application-autoscaling describe-scaling-activities --service-namespace ecs --resource-id service/CLUSTER/SERVICE --max-results 10 --profile WORK_PROFILE
aws ecs describe-services --cluster CLUSTER --services SERVICE --query 'services[0].[deploymentController.type,deploymentConfiguration]' --profile WORK_PROFILE
aws ecs list-service-deployments --cluster CLUSTER --service SERVICE --max-results 5 --profile WORK_PROFILE
aws elbv2 describe-rules --listener-arn LISTENER_ARN --profile WORK_PROFILE
```

Questions: which metric does each service track, and is it the one that moves with its load? What are min and max, and the cooldowns? Which deployment controller is in use, and would a bad release be rolled back by an alarm? Do not run the lab scripts there.

## With / without AI

- **Without AI:** the predictions, the decision paragraph, your first reading of the plan in step 5, the blind fault's first 20 minutes.
- **With AI, after your own attempt:** challenge your decision paragraph ("what load profile would flip this choice?"), explain a plan line you cannot read, or look up a CLI flag through the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)). Give it your measured table.

## Done when

- [ ] One ramp, two live policies: the table has both rows with first scale-out time, tasks at peak, CPU % and failed percentage, and you corrected the CPU model from your measurement.
- [ ] You wrote the decision paragraph and one condition that would change it.
- [ ] You switched to blue/green knowing the apply deploys, deployed `$NEW` with the poll running, saw different versions on 80 and 9001 (or recorded that the window was too short), and rolled back during the bake.
- [ ] `check-live-blue.sh` says blue is live, you ran step 7, and `./up.sh day4` would not be refused.
- [ ] You saw the plan-time error for `requests` plus BLUE_GREEN.
- [ ] You found the blind change from evidence, fixed it, revealed it, and wrote down the first clue.
- [ ] `out/service.local.tfvars` is deleted again after the blind fault and `out/image_tag` names the tag that runs.
- [ ] Your Day 3 predictions are compared with reality (one sentence on the largest miss).

## Spaced review

Fifteen minutes, closed notes; answers in [`../RECALL-OPERATOR.md`](../RECALL-OPERATOR.md).
Day 2 (yesterday, so earlier than its +3-day schedule: treat it as practice): in an access log, which `elb_status_code` and `target_status_code` combination says the load balancer, not your app, made a 502, and which two metrics say the same? Name the documented causes of a 503 and of a 504. Draw the stop sequence with its three timers.
Day 1: what must both exist for a cross-account role, and which check comes first when `AssumeRole` fails?
Mark right, partly right or missed; repeat the Predict-first of any day you missed twice.

## Teardown

Extra settings today: `labs/out/service.local.tfvars`, 20-second monitoring if you ran extra A (it goes with the service) and an image tag `d3-v2-HHMM` in ECR (kept; the repository belongs to `base`). Steps and order: [`labs/day03/teardown.md`](../labs/day03/teardown.md).
Next: [Day 4](day04.md). `./up.sh day4` needs blue live and a rolling strategy; it runs the guard for you.
