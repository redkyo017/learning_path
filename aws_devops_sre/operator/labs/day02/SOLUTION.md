# Day 2 solutions

Read after you tried. Blind-fault explanations live in `faults/SOLUTION.md` (use `./fault.sh reveal`); this file covers the lab steps and exercises.
Rows marked **inference** come from AWS rules read in the AWS pages cited here but were not observed by the author: record what you saw and correct this file.

## Predictions

1. The 30 s app. A 75 s keep-alive is above 60 s, so the ALB closes first and nothing breaks. With 30 s the target may close a connection the ALB still holds; the request sent on that reused idle connection fails with a 502. A fresh connection never hits it.
2. Deregistration first, the delay starts counting, SIGTERM arrives after deregistration completes (AWS blog order; the gap at default settings is a **check**), the app finishes in-flight requests after SIGTERM, inside `stopTimeout`.
3. No 503. All-unhealthy fails open; clients see whatever the targets answer. A 503 means no registered targets or all `unused`.
4. 504 after about 60 seconds (idle timeout; `target_processing_time` -1).
5. 503; `target_status_code` is `-` and `target:port` is `-`.
6. No lines for idle minutes: the log holds requests, not time.

## Step 3: the zero-failure deploy

Expect `not 200: 0` with the defaults (delay 30, drain 20, stop 30, keep-alive 75) for requests that finish quickly. Your measured numbers differ; record them next to these shapes:

| Variation | Expectation | Why |
|---|---|---|
| defaults, fast requests | 0 failures | every old target drains before it is killed; min 100 / max 200 keeps capacity |
| `SLOW_MS=45000`, `dereg_delay=30` | some 502s (**inference**) | a 45 s request still running when the 30 s delay ends is cut by the load balancer (documented 502 cause) |
| `SLOW_MS=45000`, `dereg_delay=300` | fewer or none, deploy takes longer | the delay is longer than the request; the container timers (drain 20, stop 30) then also matter after SIGTERM |
| `drain_seconds=0` | still 0 for fast requests if SIGTERM comes after deregistration | the load balancer has already stopped sending; the drain only matters if SIGTERM can arrive earlier (**check**) |
| `stop_timeout=10` (optional run) | 0 for fast requests; long requests are killed at 10 s after SIGTERM | SIGKILL ends the container, k6 sees a connection error (status 0) or a 502 |

The service events show the strings for deregistration; paste the exact ones here after your run (they are a **check**).

## Step 4: the table of statuses

| Toggle or command | Client sees | Log line | Metric |
|---|---|---|---|
| `GET /status/502` | 502 from the app | `elb_status_code` 502 and `target_status_code` 502; times present | `HTTPCode_Target_5XX_Count` |
| `GET /slow?ms=70000` | 504 after about 60 s | `elb_status_code` 504, `target_status_code` `-`, `target_processing_time` -1 | `HTTPCode_ELB_504_Count`; `TargetResponseTime` near 60 |
| `svc.sh count 0` | 503 | `elb_status_code` 503, `target_status_code` `-`, `target:port` `-` | `HTTPCode_ELB_503_Count` |
| port 9090 override with `grace=300`, 1 task, no healthy target, after the task started and 3 failed checks (about a minute and a half) | 503 first while the target is not yet registered or `initial` (inference), then 502 (**inference**: nothing listens, the SG admits 8080, the connection is refused) | `elb_status_code` 502, `target_status_code` `-`; request time -1 | `HTTPCode_ELB_502_Count`; `TargetConnectionErrorCount` may move |
| same, but old healthy task still registered | 200 and a looping deployment | normal | none |
| connection that gets no reply for 10 s (not reproduced today) | 504 | `request_processing_time` -1 | `TargetConnectionErrorCount` > 0 |

Short 503 windows while ECS replaces the unhealthy task are expected when the target group is momentarily empty (**inference**). If ECS rolled the deployment back, say so in your table.

## Exercises

1. The 25 s request survives the 30 s delay. `stop_timeout` must exceed 20 + 25: 46 s or more. A 45 s request needs a delay above its remaining time and `stop_timeout` of at least 66, and with a delay of 30 it can be cut by the load balancer first.
2. A: app-made 502, `HTTPCode_Target_5XX_Count`, read `/opslab/app` logs. B: no usable target, `svc.sh status` for registration. C: connected, no reply before the idle timeout, find the slow route from the request line.
3. Example answer: delay 110, drain 20, stop 110 if you promise to finish 85 s requests (20 + 85 = 105 < 110; Fargate allows at most 120), at the price of up to 110 extra seconds per deploy; or delay 30 and say that `/slow` calls over about 25 s may be cut. Either is right if written down with its cost.
4. `./day02/alb-log.sh show | awk -F '\t' '$5 ~ /^[^/]*\/-1\// {n++} END {print n+0}'` and `./day02/alb-log.sh show | awk -F '\t' '$2 ~ /^5/ && $3 ~ /[0-9]/ {n++} END {print n+0}'`. Retries: one user action, several lines. The trace id (field 18) differs per request unless the client sends one, so it does not group retries; client address plus request line in a short window approximates it. A client-supplied request id would need a log field that carries it (check).

## Decision tree: "clients see 5xx on the ALB"

1. Status code and `target_status_code` in the log: `-` means the ALB answered alone; a number means the app answered.
2. ALB alone: 503 means no target (look at registration), 504 means timeout (look at the processing times), 502 means reset or cut (look at deploys and keep-alive).
3. App answered: read the app logs for that route.
4. Is a deployment running? `svc.sh status` and `events`. Change one thing, repeat the same load.
