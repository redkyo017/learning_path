# Day 7 lab: cross-account routed connections

Read [`../../content/day07.md`](../../content/day07.md) first. Run everything from `aws_devops_sre/operator/labs`. Needs account A and account B (`ENABLE_ACCOUNT_B=true`), the image from Day 2, and an HTTP:80 ALB (the day table sets `cert_arn=` empty).
Time: build and break about 85 minutes (steps and exercises are budgeted in the day file), blind fault 25.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `ladder.sh outputs\|conn\|az\|dns\|routes\|sg\|refs` | one command per rung of the debugging ladder, both accounts | no (describe/get/list; a RAM invitation list for B) |
| `cost.sh [HOURS] [GB]` | hourly and per-GB arithmetic for every option from the course price table | no (local, no AWS call) |

Everything else is the layers: `./up.sh day7`, `./tf.sh xacct ...`, `./probe.sh a|b NAME`, `./fault.sh`.

## Steps (short form; the day file has the questions)

1. `./doctor.sh`, `./up.sh day7`. Then `./tf.sh service apply -var enable_probe=true` (opens task port 8080 to `MY_IP_CIDR` only, in A and B; forgotten on the next plain `tf.sh` call). Nothing is assumed up from an earlier day: every day ends with `./down.sh`.
2. Baseline: `./day07/ladder.sh outputs`, `./probe.sh a partner`, `./probe.sh b team`. Nothing is connected; write what you see.
3. Peering: `./tf.sh xacct apply -var enable_peering=true`, then `ladder.sh conn`, `az`, `dns`, `routes`, `sg`, and both probes.
4. References: `./tf.sh xacct apply -var enable_peering=true -var sg_mode=reference`, `ladder.sh refs`, both probes. Back with `-var sg_mode=cidr` if it fails.
5. Transit Gateway: `./tf.sh xacct apply -var enable_tgw=true`, `ladder.sh conn`, `routes`, both probes, `./day07/cost.sh 1 1`.
6. Fill in the ladder card; exercises 1 to 4.
7. `./fault.sh random --days 7-7`; diagnose; `./fault.sh restore`; `./fault.sh reveal`.

Pass the toggle with `-var` on every `tf.sh xacct` call: a `-var` is forgotten on the next call, and a bare `./tf.sh xacct apply` plans to destroy a connection you switched on. Only one connection toggle may be on at a time; a swap destroys the old one in the same apply, so both directions are down until the new one is up.

## Expected output shapes (not exact values)

- `ladder.sh outputs` with nothing on: four lines, each `(null: no toggle is on)`. With peering: `connection_type peering`, a `pcx-` id, `http://partner.opslab.internal`, `http://team.opslab.internal`.
- `ladder.sh conn` (peering): one line per account with the id, `active`, the two ranges (`10.60.0.0/16`, `10.61.0.0/16`) and B's account id. Right after an apply it can still say `pending-acceptance` for a moment.
- `ladder.sh conn` (Transit Gateway): two attachments, `available` when done (`pendingAcceptance` before A accepts); the gateway route table with both attachments associated and propagated, and its routes (both VPC ranges `active`; exit 3 when one is absent); the RAM invitation seen from B as `ACCEPTED`. An empty answer from AWS is a failure (exit 1), never a clean result.
- `ladder.sh routes`: a line per table, ending `OK: every route table checked holds an active route to the current connection (...)` (exit 0). A table without the route prints `MISSING`; a route that is not active prints `DEAD`; a route to an older connection prints `STALE`; each gives exit code 3.
- `ladder.sh dns`: `partner` in A and `team` in B, TTL 30, each pointing at a load balancer name.
- `probe.sh a partner`: `{"target":"partner","upstream_status":200,"elapsed_ms":N}`. A failure is HTTP 502 with an `error` text. An `elapsed_ms` near 5000 is the app's own 5-second timeout (read from `app/main.go`, not observed).
- `cost.sh 1 1`: Transit Gateway 0.1400 per hour, total 0.1600 for 1 hour and 1 GB; peering 0.0000 per hour with a total `0.0000+` (the cross-AZ per-GB rate is `check`).

## If something fails

| You see | Look at |
|---|---|
| `up.sh` refuses day7 | `ENABLE_ACCOUNT_B=true` in `lab.env`, then `./doctor.sh` |
| `xacct` apply stops with "HTTP on port 80" | service has a certificate: `cert_arn` must be empty (day table); run `./up.sh day7` again |
| "needs an INTERNAL ALB" | the service was not moved to `alb_internal=true`: `./up.sh day7` does it (edge first) |
| "different AZ IDs" for the Transit Gateway | `ladder.sh az`; fix `az_ids` in base |
| peering stays `pending-acceptance` | the accepter step in B; `ladder.sh conn` shows both views; the request expires after 7 days |
| `probe.sh` times out | `enable_probe` applied? `MY_IP_CIDR` still your address? |
| `COULD NOT READ` or `ERROR:` from `ladder.sh` | the helper exits 1 on purpose; it never prints a clean result for a call that failed |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
