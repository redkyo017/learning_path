# Day 8 lab: PrivateLink and VPC Lattice, then Checkpoint 2

Read [`../../content/day08.md`](../../content/day08.md) first. Run everything from `aws_devops_sre/operator/labs`. Needs account A and account B (`ENABLE_ACCOUNT_B=true`), the image from Day 2, an HTTP:80 ALB. Nothing from Day 7 is assumed to be up.
Time: lab steps 1 to 4 about 42 minutes, exercises 29, teardown 15, then the 40-minute checkpoint.

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `pl-probe.sh azids\|services\|conns\|endpoints\|nlb\|lattice` | zone IDs, endpoint services and principals, connection states, endpoints, NLB target health, Lattice objects and the RAM invitation | no (describe/get/list) |

Day 7's `ladder.sh` (rungs for names, routes and security groups) and `cost.sh` (hourly and per-GB sums) are used again. `./probe.sh a|b NAME` asks the app to call a name.

## Steps (short form; the day file has the questions)

1. `./doctor.sh`, `./up.sh day8` (builds everything from a torn-down start; the day table passes no toggle to xacct), then `./tf.sh service apply -var enable_probe=true`.
2. `./day08/pl-probe.sh azids`, `./day07/ladder.sh az`.
3. `./tf.sh xacct apply -var enable_privatelink=true`, then `pl-probe.sh services`, `conns`, `endpoints`, `nlb`, `./day07/ladder.sh outputs`, `./probe.sh a partner`, `./probe.sh b team`, `./day07/ladder.sh routes` (expect `MISSING`, exit 3).
4. `./tf.sh xacct apply -var enable_lattice_resource=true`, then `pl-probe.sh lattice`, `endpoints`, `./probe.sh a overlap`.
5. Stretch, by hand (below).
6. Exercises 1 to 4, teardown, then [`../../content/checkpoint2.md`](../../content/checkpoint2.md) with no terminal.

Pass the toggle with `-var` on every `tf.sh xacct` call: a `-var` is forgotten on the next call, and a bare `./tf.sh xacct apply` plans to destroy the connection. Only one of peering, Transit Gateway, PrivateLink and Lattice may be on; a swap destroys the old one in the same apply.

## Expected output shapes (not exact values)

- `pl-probe.sh azids`: two lists of zone name and zone ID, for example `ap-southeast-1a apse1-az2`; the names and IDs pair differently in the two accounts.
- `pl-probe.sh services`: two endpoint services in B and A (partner and team), state `Available` (a service state, spelled as the service-configuration call returns it), acceptance `True`, two zone names, allowed principal `arn:aws:iam::<other account>:root`.
- `pl-probe.sh conns`: one row per provider with a connection state of available after the accepter ran. Pending acceptance shortly after an apply, or rejected, means calls time out. The CLI page's example prints `pendingAcceptance` while its Output section lists PascalCase, so read the case from what the call returns; the console capitalises the words.
- `pl-probe.sh endpoints`: A has an `Interface` endpoint, B has one; with Lattice, A has a `Resource` endpoint (type name as the API returns it: check).
- `pl-probe.sh nlb`: the ALB (an `arn:` target) `healthy`; a failing one carries a reason such as `Target.Timeout`.
- `pl-probe.sh lattice`: JSON for the resource gateway and the configuration in B; the invitation in A `ACCEPTED`.
- `probe.sh a partner`, `b team`, `a overlap`: `{"target":NAME,"upstream_status":200,"elapsed_ms":N}`. A failure is HTTP 502 with an `error`; `elapsed_ms` near 5000 is the app's own 5-second timeout.

## Step 5 - Lattice service by hand (stretch; not tested, several parts are "check")

Order, from the pages it cites: (1) a service network in B; (2) a target group of type IP or instance in B's overlap VPC pointing at the overlap tasks; (3) a service with a listener on port 80 forwarding to it; (4) associate the service with the network; (5) associate A's VPC with the network, with security groups that allow the Lattice managed prefix list `com.amazonaws.ap-southeast-1.vpc-lattice`; (6) the targets' groups must allow the same list or health checks fail ([security groups](https://docs.aws.amazon.com/vpc-lattice/latest/ug/security-groups.html)); (7) share the service or the network with RAM to A and accept within 12 hours; (8) call the service's generated name from A. Only the VPC owner can associate a VPC, and the target group and its targets must be created by the service's account ([create target group](https://docs.aws.amazon.com/vpc-lattice/latest/ug/create-target-group.html)).
Record each step's result and any message you could not explain. Teardown in reverse order: consumer association, share, service-network associations, service, target group, network. Do it before `./down.sh`.

## If something fails

| You see | Look at |
|---|---|
| a precondition about "AZ ID in common" | `pl-probe.sh azids`: no zone ID shared between A's private subnets and B's subnets (or the overlap subnets) |
| "no image tag" | run `./build-push.sh` (Day 2); `tf.sh` passes the tag itself |
| "HTTP on port 80" | the service has a certificate; run `./up.sh day8` again (cert empty) |
| endpoint or connection stays `pendingAcceptance` | `pl-probe.sh conns`; the accepter resource does it within the apply |
| `probe.sh a overlap` times out | the overlap NLB's targets (they take a minute after the apply), the gateway's outbound rule, the invitation (`pl-probe.sh lattice`) |
| `ERROR:` or `COULD NOT READ` from the helper | it exits 1 on purpose; it never prints a clean result for a call that failed |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
