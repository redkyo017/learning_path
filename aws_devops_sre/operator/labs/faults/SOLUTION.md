# Fault drills: solutions

Spoiler warning. Do not read below the "How it works" section (which is safe to read) until you have diagnosed a fault, and do not open
`faults/NN.sh`, `fault-targets.json` or the files in `STATE_DIR`: the scripts name the object they change. After a blind
`./fault.sh random`, `./fault.sh reveal` asks first and then prints only the section for the active fault (or, after
`restore`, for the last one).

## How it works

- Run only in your personal lab account. Every script loads `lab.env`, cleans the ambient `AWS_*`/`TF_*` environment (a
  `TF_VAR_*` variable is refused), then calls `require_account` and `require_region` before any AWS call and stops if the
  profile's account is not the one in `lab.env`.
- `./fault.sh targets` lists numbers and day ranges. `./fault.sh random --days 2-6 [-y]` picks a number that fits the days
  and the layers applied now (each script's read-only `check` decides), applies it, and prints the same text whichever
  fault it chose, whether the call worked or failed (the details of a failure go to `STATE_DIR/trace`, mode 600; reading
  it reveals the cause). When the chosen days include account B faults the prompt names both accounts.
  Only one change can be active; a second `random` or `inject` is refused.
  `./fault.sh restore` (or `faults/NN.sh restore`) puts the saved value back. `inject` asks unless `-y`.
- Before changing anything, the script saves the current value and the value it is about to write to
  `STATE_DIR/hold.json` (mode 600, created atomically and never replaced, so two injects cannot both save) and the
  number to `STATE_DIR/last`. The default `STATE_DIR` is `$HOME/.opslab`. Mode 600 only keeps the file from other users;
  you own it and can read it. A call that fails after the save leaves the record and `restore` works.
- `restore` needs no Terraform: the record holds every id it needs. It puts the saved value back only when the object
  still has the value the change wrote. If the value is neither the original nor the written one (you or Terraform
  changed it since) it refuses and does not overwrite it. If Terraform already put the original back it says "already" and removes the record. It removes the record only
  after reading the restored value back. If the recorded object is gone it first looks for the same object by the current
  Terraform outputs (after a `down.sh` and `up.sh` it may find a new one that is already at the original value and say
  "already"); if it finds nothing it stops with a message; run `./fault.sh forget` (it asks first and touches nothing in AWS) to drop the record. A damaged, linked or
  foreign record is refused the same way.
- Every target must carry the lab name prefix (`NAME_PREFIX`, as a name or a Name tag) both at inject and at restore, so a
  typo in `fault-targets.json` cannot hit another resource. The labs and the capstone use the same `NAME_PREFIX`; do not
  change it while a layer has state.
- `fault-targets.json` maps neutral keys (`tNNa`, `tNNb`) to targets. A value `@layer:output` is read with `tf_out` from
  that layer's Terraform outputs (the output contract: `base`, `service`, `edge`, `xacct`). A plain value is used as is,
  so on the capstone you can write the ids of your own stack there. A missing layer or a `null` output stops the script
  before any change and the message names the day and command.
- A wait marked "check" is an estimate no AWS page backs; measure it.
- Send steady traffic while you diagnose: run three loops in parallel, each requesting the same URL and then pausing a random 1 to 3 seconds, for about ten minutes. A single request does not show intermittent faults; paced
  loops do (for example three copies of `while true; do curl -s -o /dev/null -w '%{http_code} %{time_total}\n' URL; sleep $((RANDOM % 3 + 1)); done`).
  On every draw also redeploy once (`./day02/svc.sh redeploy`, then `wait 20`) and send one short burst of load.
- Recovery with Terraform: the day table's `xacct` step passes no toggles, and a `-var` is forgotten on the next call
  (`layers/xacct/README.md`). A bare `./tf.sh LAYER apply` can therefore plan to destroy a connection or a scaling target
  you switched on. Pass the same `-var` values you used, or keep them in `labs/out/LAYER.local.tfvars`, and read the plan
  before you say yes. Every recovery command below follows this.

## Spoilers: what the set touches

Do not read this section before a blind draw: it names the kinds of objects the faults change.

- `restore` for fault 10 removes only the one rule it added.

- Faults 12-14 use account B and refuse unless `ENABLE_ACCOUNT_B=true`. Fault 08 is only picked when `DOMAIN_NAME` is set.
- Each change is the smallest API call that does the job and records the exact object: the security group rule
  descriptor, the CloudFront ETag and full distribution config, the web ACL lock token and rule list, the ECS service task
  definition, the scaling target limits, the IAM attachment, the route, the endpoint connection state.
- Cost: nothing here adds a standing charge. The ECS faults register one extra (free) task definition revision and start a
  deployment, which runs extra tasks for a few minutes (price per hour in COST.md); requests you send to CloudFront and
  the web ACL count as usual.
- Terraform and drift: faults 01-13 change an attribute or object that Terraform manages, so a `terraform apply` of
  that layer also repairs them (read the plan, as always); run `./fault.sh restore` first anyway. While a change is
  active a plan shows drift. The extra task definition revisions from 03-05 stay registered and are not in state.
  Fault 14 is the exception, see its section.
- Fault 04 is never picked by `random` (it is still listed and runs by number: `faults/04.sh inject`); see its section.

## Fault 01

Change: the task security group rule that admits the load balancer now uses port 8081 instead of 8080 (rule modified in
place, id unchanged). Symptom: new connections from the ALB to the tasks time out, targets turn unhealthy and clients get
504 once the ALB's connect attempts time out. Existing tracked connections can keep working for a while after a rule is
removed or changed (https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html), so the
first minutes can look healthy. Evidence: `describe-security-group-rules` on the task SG against the container port;
Reachability Analyzer from the ALB ENI to a task ENI; target health reason `Target.Timeout`. A security group or NACL drop
looks like a timeout; a refusal means the host answered. Fix: restore the rule (script, or apply of `service`). Wait: a
minute or two. Prevention: reference the ALB SG from the task SG and test with Reachability Analyzer after any SG change.

## Fault 02

Change: the target group that carries the production rule's traffic (the one with the weight, read from the rule, so it
follows a blue/green swap) gets health check path `/health`. The app serves `/healthz` and `/readyz` (the lab default is
`/readyz`). Symptom: targets turn unhealthy after the threshold (3 failures at 15 s); ECS marks tasks unhealthy and
replaces them; if all targets are unhealthy the ALB may still send traffic to all of them (check), so the symptom can be
flapping rather than a clean outage. Evidence: `describe-target-health` reason `Target.ResponseCodeMismatch`, ECS service
events, `curl` of `/health` against a task (404; the app logs no requests; the task security group admits your address only with `enable_probe` on). Fix: path back to `/readyz` (script or apply
of `service`, variable `health_path`). Wait: one to three minutes.

## Fault 03

Change: a new task definition revision identical to the current one except `READY=false`, and the service is updated to
it. Symptom: a deployment starts, new tasks run but fail `/readyz` (503), never become healthy, the rollout stalls. Under
ROLLING the circuit breaker may roll it back on its own (check how long); under BLUE_GREEN the green side never passes
and you stop the deployment yourself. Old tasks keep serving. Evidence: `describe-services` events and deployment state,
`describe-target-health` on the new targets. Fix: service back to the saved revision (script, or apply of `service`).
Wait: several minutes for the rollout (check). If the breaker already rolled back, `restore` says "already".

## Fault 04

Not picked by `random` until a live run shows it fails. Change: a new revision with `KEEPALIVE_SECONDS=2`, service updated. The ALB idle timeout is 60 s by default
(https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html), so the app now
closes connections the ALB still wants to reuse. AWS says the 502 happens when the ALB sends a request before the close
packet from the target arrives, so the window is narrow: the failure rate is low and may be zero in a short run. A single
curl will not show it; use the traffic recipe above and watch for a while (check: no live run has confirmed a visible rate).
Evidence: `HTTPCode_ELB_502_Count`, ALB access logs with `target_status_code`
`-` and 502. `TargetConnectionErrorCount` is not the metric: it counts connections the ALB could not establish
(https://repost.aws/knowledge-center/504-error-alb), not resets of reused ones. Fix: back to 75 (script or apply of
`service`). Wait: several minutes for the rollout (check). Prevention: the app keep-alive must exceed the ALB idle timeout.

## Fault 05

Change: a new revision whose `TARGETS` entry named `self` (the app calling its own `/healthz`, healthy at baseline on every
day) points at the app's own `/slow?ms=8000`, service updated. Symptom: everything else is fine; `GET /call/self` now takes
about 5 s and returns 502 with `elapsed_ms` near 5000, because the app's HTTP client times out at 5 s. Evidence: the
response body and `elapsed_ms` against the baseline of the same call, the latency alarm (the p95 deployment alarm can trip and ECS may undo the deployment, as in fault 03). Fix: restore the `TARGETS` value
(script or apply of `service`). Wait: several minutes (check). Prevention: timeouts in the caller shorter than the load
balancer's, an alarm on dependency latency.

## Fault 06

Change: the AWS-managed execution policy `AmazonECSTaskExecutionRolePolicy` is detached from the task execution role (found
through the service's task definition). Symptom: running tasks are untouched; the next task start fails with a stopped-task
reason such as `ResourceInitializationError: unable to pull secrets or registry auth` (Fargate platform 1.4; see
https://repost.aws/knowledge-center/ecs-unable-to-pull-secrets). Trigger it by deploying or stopping a task. Evidence:
the stopped task's reason in `describe-tasks`, the role's attached policies, CloudTrail `GetAuthorizationToken` AccessDenied.
Fix: attach the policy again (script or apply of `base`). The detach also removes the log permissions the policy bundles.
Prevention: do not edit the execution role by hand; alarm on running tasks below desired.

## Fault 07

Change: the scaling target's maximum capacity is set equal to its minimum. Symptom: Application Auto Scaling acts at the
call, not at a later decision: when the current count is above the new bound it brings the service down to it
(https://docs.aws.amazon.com/autoscaling/application/APIReference/API_RegisterScalableTarget.html), so the task count drops
to the minimum within moments and load (`/burn`) cannot raise it. Evidence: `describe-scalable-targets` (min equals max),
`describe-scaling-activities --include-not-scaled-activities` (without the flag, activities that did not scale are not
listed), CPU above target. Fix: restore both limits with the script. An `apply` of `service` also repairs them, but Day 3's table sets
`scaling_mode=none`, so an apply with that value removes the scaling target and its policy: rerun it with the same
`scaling_mode` and capacity values you had (in `labs/out/service.local.tfvars`) and read the plan. `restore` does not bring the old desired
count back; the policy scales out again once the limits allow it. Prevention: alarm on a service pinned at max or min.

## Fault 08

Needs `DOMAIN_NAME` (random only picks it then). Change: the default cache behaviour uses the managed origin request policy
`AllViewer` instead of `AllViewerExceptHostHeader`, so the viewer's Host reaches the origin instead of the origin's own name
(https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html). Symptom:
the origin certificate must cover the origin domain name or the forwarded Host
(https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html); this
lab's regional certificate covers only `origin.<domain>`, so with a domain CloudFront returns 502. Without a domain the
ALB listens on HTTP and ignores Host: the only change is `host` in `/echo` (so random never picks it then). Evidence:
`/echo` field `host`, the behaviour's origin request policy, CloudFront 502 with `X-Cache: Error from cloudfront`. Fix:
restore the policy (script or apply of `edge`). Wait: CloudFront deploys changes in minutes (check). A distribution whose
behaviour had no origin request policy is restored by deleting the key.

## Fault 09

Change: the default cache behaviour uses the managed cache policy `CachingOptimized` instead of `CachingDisabled`: minimum
TTL 1 s, default 86,400 s, no query string in the cache key
(https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html). `/slow?ms=1` and
`/slow?ms=9000` then return the first response. Symptom: query parameters seem ignored, `X-Cache: Hit from cloudfront`, `Age`
grows. Evidence: two requests with different query strings, `X-Cache`, `Age`, the behaviour's cache policy. Fix: restore the
policy (script or apply of `edge`). Wait: CloudFront deploys in minutes (check). The lab's `/cache/*` behaviour already keys
no query string by design, so the fault uses the default behaviour, where the app does read the query.

## Fault 10

Change: one rule named `extra-rule` is added to the lab web ACL (CLOUDFRONT scope, us-east-1) that blocks URI paths starting
with `/status`. Needs `enable_waf` (Day 5). The ACL is read and written with its lock token; the record holds the token and
the prior rule list, and the update passes `--cli-binary-format base64` so a user config of `raw-in-base64-out` cannot
re-encode the rule strings. Symptom: `/status/200` returns 403 from CloudFront while other paths work. Evidence: WAF logs
`terminatingRuleId`, sampled requests, the rule's CloudWatch metric. Fix: remove the rule (script, which removes only that
rule, or apply of `edge`). Wait: about a minute (check). Prevention: new rules start in Count mode.

## Fault 11

Change: the rule that admits the CloudFront prefix list on the ALB security group keeps its source and moves to the next
port (80 to 81, or 443 to 444), edited in place. (AWS documents that an existing rule cannot be changed to use a prefix
list, https://docs.aws.amazon.com/vpc/latest/userguide/managed-prefix-lists-referencing.html, so the source is left alone;
whether the port edit of a prefix-list rule is accepted is a check, and a refusal leaves a record that `restore` clears.)
Needs the prefix-list ingress (Day 4). Symptom: requests through CloudFront time out (504) after tracked connections end
(see fault 01). Evidence: compare the rule's port with the listener port, CloudFront 504; Reachability Analyzer can test the
path from the internet gateway to the ALB's network interface
(https://docs.aws.amazon.com/vpc/latest/reachability/how-reachability-analyzer-works.html). Fix: restore the port (script or apply of `service`). Wait: a minute or two.

## Fault 12

Needs B and a routed connection (Day 7, peering or transit gateway). Change: in account B the route to VPC A's range is
deleted from B's route table. Symptom: requests reach B (the path A to B works) but replies find no route: calls from A to
`partner` time out. It is the return-route case: an asymmetric path. Evidence: B's route table and the connection's route entries (B-only). Reachability Analyzer across the two accounts
works only when both belong to the same organization from AWS Organizations
(https://docs.aws.amazon.com/vpc/latest/reachability/how-reachability-analyzer-works.html); otherwise run it from account B
with an IP address as the destination. Fix: recreate the route with the same target (script, or apply of `xacct` with the toggles you use, see "Recovery with Terraform"; xacct owns the route). Wait: seconds. Prevention: every routed link needs a route on both sides and a test in both
directions.

## Fault 13

Needs B (Day 7). Change: in account B the security group rule on the partner load balancer that admits A's address range
has its allowed source range replaced by a documentation range (192.0.2.0/24), so A's addresses no longer match. Symptom: calls from A to `partner` time out although routes
and DNS are right (tracked connections may keep working briefly, see fault 01). Evidence: `describe-security-group-rules` on
the load balancer SG in B (B-only); Reachability Analyzer names the security group only when both accounts are in the same
organization, otherwise run it from account B. Fix: restore the source (script, or apply of `xacct` with the toggles you use, see "Recovery with Terraform").
This drill covers the CIDR rule only: the default `sg_mode` is cidr, EC2 cannot change a rule between a CIDR and an SG
reference in place, and the cross-account SG reference is taught in the Day 7 lab text. It refuses when the rule is a
reference.

## Fault 14

Needs A and B and the PrivateLink connection (Day 8). Change: in account B the service owner rejects the connection from A's
endpoint (`reject-vpc-endpoint-connections`); AWS documents that a provider can reject a connection
(https://docs.aws.amazon.com/vpc/latest/privatelink/concepts.html). Symptom: the endpoint state is `rejected`, calls from A
to `partner` time out; `verify-teardown.sh` reports a `rejected` endpoint as a leftover, because it still bills. Evidence: `describe-vpc-endpoints` state in A, `describe-vpc-endpoint-connections` in B (the API
lists the states in PascalCase (`Available`, `Rejected`, `PendingAcceptance`) while its example prints `pendingAcceptance`; the script compares case-insensitively). Fix: accept the
connection again (script; the state passes through `pendingAcceptance` and the script waits up to a few minutes). That a rejected
connection can be accepted again is not documented on the pages read (check). If `accept` fails, replace the endpoint with the toggle that is in use:
`./tf.sh xacct apply -var enable_privatelink=true -replace='aws_vpc_endpoint.partner[0]'` (add any other xacct toggles you
use, or keep them in `labs/out/xacct.local.tfvars`; without the toggle the plan destroys the connection; the address is in
`layers/xacct/privatelink.tf`; the accepter and the DNS record that depend on it are recreated in the same plan; read it
first). `./fault.sh restore` then finds the new endpoint through the outputs and normally says "already"; use
`./fault.sh forget` only if it cannot. Terraform does not repair this fault by itself: its state still says accepted (check
what the plan shows).
