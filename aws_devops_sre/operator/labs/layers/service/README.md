# service layer

ALB (access logs, two target groups, production rule, test listener 9001 for blue/green), ECS Fargate service (arm64 256/512, tasks in the public subnets with public IPs), autoscaling, CloudWatch alarms, and an optional partner service in account B built from the same module (`modules/ecs_service`). Reads the base layer from `../base/terraform.tfstate`; never reads edge or xacct state.

```sh
cd aws_devops_sre/operator/labs
./build-push.sh
./tf.sh service plan
./tf.sh service apply
```

`lab.env` holds the accounts and profiles, and `MY_IP_CIDR`, which `tf.sh` passes as `allow_cidrs`; `build-push.sh` writes the image tag that `tf.sh` passes as `image_tag`. Run every command from `aws_devops_sre/operator/labs/` through `./tf.sh` (it checks the accounts, builds the identity variables from `lab.env`, applies the current day's settings from `labs/out/day`,
then `labs/out/service.local.tfvars` if you made one, then any `-var` you pass). Do not run bare `terraform apply`. Do not create a `terraform.tfvars` here: `tf.sh` warns about it because Terraform would load it behind the script's back. Do not set `alb_internal`, `ingress_mode`, `origin_mode` or `cert_arn` in `service.local.tfvars`: `up.sh` refuses it, because the day table decides them. `./up.sh dayN` does the same plan, confirm and apply for you. The file `terraform.tfvars.example` stays only as a list of the variables.

**The image tag must exist in ECR before apply.** Tags are immutable. This layer does not build or push; `./build-push.sh` does. With a missing tag the tasks never start and the deployment fails. The apply itself does not wait for a steady state (`wait_for_steady_state` is unset), so watch `aws ecs describe-services`; on a first deployment the breaker has no earlier COMPLETED deployment to roll back to, so it stalls instead. Account B pulls the same tag from A's repo.

## Variables you will change in drills

| Variable | Default | Notes |
|---|---|---|
| `image_tag` | required | Also the app `VERSION`. A new tag = new task definition = a deployment. |
| `deployment_strategy` | `ROLLING` | `BLUE_GREEN` adds the test listener (9001, `allow_cidrs`; the VPC CIDR when internal). |
| `scaling_mode` | `none` | `none cpu cpu_highres requests step`. `requests` + `BLUE_GREEN` is a plan-time error. |
| `desired_count` | 2 | Creation only (the service ignores later changes). Use `aws ecs update-service --desired-count`. |
| `dereg_delay` / `grace` | 30 / 30 | Target-group delay; ECS health-check grace. |
| `stop_timeout`, `drain_seconds` | 30, 20 | Keep `stop_timeout > drain_seconds + longest request`. Not enforced: break it on purpose. |
| `app_keepalive` | 75 | Keep above the ALB idle timeout (60 s) or idle connections give 502. |
| `app_port_override` | 8080 | Changes only the app's `PORT` (app service, never the partner); the ALB still checks 8080. See "Day 2 port fault" for the order. |
| `app_ready` | true | App `READY`. false makes `/readyz` return 503. |
| `health_path` | `/readyz` | ALB health check. `/healthz` is always 200 and would hide readiness. |
| `partner_cross_zone` | true | Partner NLB cross-zone (see Partner). |
| `enable_probe` | false | Opens `allow_cidrs` to task port 8080 in A and B for one drill. Turn it off afterwards. |

## Ingress

| `ingress_mode` | Needs | Opens |
|---|---|---|
| `public` | `alb_internal = false` | `allow_cidrs` on 80 (and 443 with `cert_arn`) |
| `cloudfront_prefix_list` | `alb_internal = false` | CloudFront origin-facing prefix list on ONE port: 80, or 443 with `cert_arn` (the list weighs 55 of the default 60 SG rules) |
| `vpc_origin` | `alb_internal = true` | same prefix-list rule; the ALB sits in the private subnets |

Incompatible combinations fail at plan time. **Changing `alb_internal` replaces the ALB** (new DNS name); read the plan before applying (Day 6 order: edge to `none`, then this layer, then edge to `vpc_origin`).

## Scaling and 20-second metrics

`cpu_highres` creates only the `ECSServiceAverageCPUUtilizationHighResolution` policy. Provider 6.74.0 has no argument for 20-second service metrics: on Day 3 run the CLI step (`aws ecs update-service --monitoring ...`), wait for that deployment, then apply with `cpu_highres`.

## Deployments

- ROLLING: min 100 / max 200, circuit breaker with rollback, tasks register in `tg_blue` only.
- BLUE_GREEN: the production rule forwards blue 100 / green 0 and ECS rewrites the weights (the rule action is in `ignore_changes`). The circuit breaker is OFF here for blue/green, because the AWS pages disagree on whether it works with native blue/green. A green that never turns healthy is not caught by the two deployment alarms (they only count ALB traffic); the deployment waits in its stage, which may last up to 24 hours before it fails. Stop it yourself: `aws ecs stop-service-deployment --service-deployment-arn ARN --stop-type ROLLBACK`.
- Deployment alarms (`target-5xx`, `p95-latency`) roll a deployment back. If one is already in ALARM when a deployment starts, ECS ignores the alarms for that deployment: wait for OK first. `/slow` and `/status/5xx` drills during a deploy can trip them and roll it back.
- `load_balancer.advanced_configuration` is sent for both strategies, so the service already carries the production rule when rolling; ROLLING keeps `tg_blue` as its target group and has no test rule. Flipping to BLUE_GREEN still changes the service's `test_listener_rule` (null -> ARN) in the same update as the strategy.

## Switching strategy

Strategy flips cannot be validated statically (mock tests only check the generated configuration, not ECS behaviour); the points marked check need a live plan/apply.

- ROLLING -> BLUE_GREEN: AWS documents this as two steps (first the service carries `advancedConfiguration` under a rolling deployment, then the strategy changes). This layer already sends `advanced_configuration` while rolling, so one apply should be enough. `test_listener_rule` and the strategy still change together, so a live rejection is possible (check). Fallback: run `aws ecs update-service --force-new-deployment` and wait for it to complete (this starts the rolling deployment AWS asks for), then flip `deployment_strategy`; if that is rejected too, the test rule must exist and be sent first, which needs a change to this layer. Never flip with a deployment in progress.
- BLUE_GREEN -> ROLLING, or any ALB replacement (`alb_internal` flip): a finished blue/green deployment may leave the production rule at green 100 / blue 0, while ROLLING registers tasks in blue (expect 503; inference). Before either, run one more blue/green deployment until blue is live again and no deployment is running. Check with `bash check-live-blue.sh` (read-only; `up.sh` calls it). An ALB replacement recreates the rule at blue 100, so green-live tasks would be orphaned. The BLUE_GREEN -> ROLLING apply also destroys the test listener and rule before the service update (seen on a stub); whether `create_before_destroy` on them would reorder this is a check, not done.
- `alb_internal` flip: because the production rule is sent under ROLLING too, the replacement also updates the ECS service (new rule ARN) and probably starts a deployment (inference). Run `check-live-blue.sh` first and expect the DNS name to change.

## App dependency names (`TARGETS`)

The app's `/call/NAME` reaches `partner`, `team` and `overlap` (names that exist only once `xacct` creates its private zones, Day 7+) and `self`, which calls the app's own `/healthz` on localhost and answers 200 on every day. Use `/call/self` as a baseline for dependency-latency exercises.

## Day 2 port fault (`app_port_override`)

A plain apply shows 200s, not 502: with ROLLING min 100 and healthy old tasks still registered, clients keep hitting them while the new tasks fail and the deployment loops until the breaker trips ([research brief 02](../../../../docs/superpowers/research/2026-11-29/02-alb-ecs.md), section 4.4a). Do this in order, with `scaling_mode = none`:

1. `aws ecs update-service --desired-count 0 ...` and wait until no tasks run (expect 503: no registered targets).
2. Apply with `app_port_override = 9090`; wait for that deployment to complete.
3. `aws ecs update-service --desired-count 1 ...`: the task starts, nothing listens on 8080.
Expected, per condition (all INFERENCE from the RST/timeout rules; record what you see):

| Condition | Client sees |
|---|---|
| Nothing listening, SG allows 8080, no healthy target | 502 (connection refused = RST) |
| Task SG ingress from the ALB removed | 504 (10 s connect timeout) |
| Desired count 0 / no registered targets | 503 (documented) |
| Healthy old task still registered (rolling, min 100) | 200; deployment loops to the circuit breaker |

Undo: apply with `app_port_override = 8080`, wait for the deployment, `--desired-count 2`. The partner has its own fixed env and is never touched by this drill.

## Partner service (account B)

`enable_account_b = true` adds, in VPC B: `opslab-b-partner` cluster, service (1 task), task SG, log group `/opslab-b-partner`, and an internal NLB `opslab-b-partner` (TCP 80 -> target port 8080, target type ip, health check HTTP `/readyz` on 8080). The NLB has its own SG, attached at creation (it cannot be added to an NLB created without one); the SG has no ingress rules, because xacct adds A -> B (and B -> A) rules, and its egress goes to the task SG on 8080 only. The task SG admits only the NLB SG (plus your CIDR with `enable_probe`), never VPC A. The partner env is fixed (PORT 8080, keep-alive 75, drain 20, READY true).

Outputs for xacct: `partner_nlb_arn`, `partner_nlb_dns_name`, `partner_nlb_zone_id`, `partner_nlb_sg_id` (null while B is off). The base layer must be applied with B enabled first (a precondition says so).

Cross-zone is on by default (`partner_cross_zone = true`): with one task in two AZs, one NLB zone has no target, and the lab favours stability since traffic is tiny (inter-AZ data is charged, negligible here). With it off, an NLB with no healthy target in a zone withdraws that zone's IP from its DNS name (https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-troubleshooting.html); clients holding that IP, or all clients if every zone is empty (fail-open), still see failures. The `aws.partner` provider fails closed when B is off. To remove B, destroy it while the flag is still `true`, then flip the flag.

## Access logs

`<name_prefix>-alb-logs-<account>-<region>`, 1-day expiry, `force_destroy`, public access blocked, SSE-S3. The diag role in A can read the `alb/` prefix. Logs arrive in 5-minute files, so wait before looking.

Offline check: `terraform init -backend=false && terraform test`; contract: `bash ../../tests/contract.sh service`.
