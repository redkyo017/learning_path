# Day 9 capstone: lab mechanics

The paper (what to build, the rules) is [`../../content/capstone.md`](../../content/capstone.md). This file is the commands. Run everything from `aws_devops_sre/operator/labs`. Needs account A and account B (`ENABLE_ACCOUNT_B=true`), the image from Day 2 (`out/image_tag`), and `NAME_PREFIX` unchanged since Day 1.
Time: setup 15 to 30 minutes of waiting, then 90 + 60 + 30 on the clock, teardown about 15. Cost: [about $0.42 to $0.91](../../content/capstone.md).

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `check.sh` | Part 1: objective checks of your stack (outputs, healthy targets, scaling, direct ALB access, WAF, B reaches A) | no (describe/get/list and plain HTTP requests) |
| `partner/` | Terraform root for the given partner service in B and its NLB; `./up.sh day9` applies it | yes, account B, before the clock |
| `work/` | where you build: `service/`, `edge/`, `xacct/`, and the link `base` | yours |
| `RUBRIC.md` | scores Parts 2 and 3 and the pass rule | no |
| `SOLUTION.md` | reference design, causes, model defence: for after the capstone, never open during the clock | no |
| `teardown.md` | removal in the only order that works | yes |

## Setup (before the clock)

**Resuming, or on the overrun path?** If the state files in `capstone/work` hold resources (an interrupted session), or you have started the overrun path below, do not run this setup: it would destroy the partner service under your connection, or the reference stack you are building. In a resumed session export `LAYERS_DIR=$PWD/capstone/work` and carry on; on the overrun path follow its steps; or go to [`teardown.md`](teardown.md).

Day 8 ended with `./down.sh`. Start from that, so nothing from Day 7 or 8 is assumed up. Day 8's `./down.sh` keeps the reference edge, which holds a cache policy with a fixed name that a learner edge could collide with (and, with a domain, the alias and the certificates). Remove it too, in this order: first `unset LAYERS_DIR` so every script looks at the reference layers, then `./down.sh`, then the edge while `DOMAIN_NAME` still has the value it had on Day 8:

```sh
unset LAYERS_DIR
./doctor.sh
./down.sh
./tf.sh edge destroy
./verify-teardown.sh --allow-edge
```

Deleting a distribution waits for it to be disabled, so this can take 15 minutes or more. Day 9 runs without a domain: if `DOMAIN_NAME` is set, edit `lab.env` now so it reads `DOMAIN_NAME=`. `check.sh` refuses to run while `DOMAIN_NAME` is set. Then:

```sh
./up.sh day9
```

The first four commands are safe to run on an already torn-down account. `./up.sh day9` builds base (if missing) and the partner service in B (about 5 to 10 minutes: the NLB and the first task), asking before each apply. If `./up.sh day9` says there is no image tag, run `./build-push.sh` once and rerun it. If a fault drill from an earlier day is still recorded, it warns and asks before going on: answer no, run `./fault.sh restore`, and rerun it.

Then prepare the work folder. `base` is shared with the reference stack, so it is a link:

```sh
mkdir -p capstone/work/service capstone/work/edge capstone/work/xacct
[ -L capstone/work/base ] || ln -s ../../layers/base capstone/work/base
export LAYERS_DIR=$PWD/capstone/work
./tf.sh base output vpc_a_id
./tf.sh partner output partner_nlb_dns_name
```

Both outputs must print a value (with account B off, the second one has nothing to print: skip it). With `LAYERS_DIR` exported, `tf.sh`, `fault.sh`, `probe.sh` and `check.sh` find base, service, edge and xacct under `capstone/work`; the partner root always lives in `capstone/partner`. The export lasts for this terminal only: export it again in a new one. Do not open `layers/service`, `layers/edge` or `layers/xacct`; opening `layers/base` is unnecessary, its outputs are in the paper.

Start the timer.

## While you build

- `./tf.sh service plan`, then `./tf.sh service apply`, and the same for `edge` and `xacct`. Root order follows what reads what: service, then edge, then xacct. A root that has no state yet may need the one before it applied first.
- Toggles go on the command line, `-var`, every time. Nothing is persisted in a file.
- `./tf.sh partner output` shows the partner NLB: its DNS name, zone ID and security group, which your connection must reach and open.
- `./day07/ladder.sh ...` works on your stack because of `LAYERS_DIR` and needs your `service` outputs. `./probe.sh a ...` does not: it needs the service layer's `enable_probe` variable, which your roots do not have. To test A calling B use `curl` on `https://<your distribution_domain>/call/partner`; `./probe.sh b team` needs the opening described next.
- `./capstone/check.sh` any time in Part 1. In Part 2 only after your cause and fix are written down: its failure lines name wrong objects.

### The B reaches A check

The partner task's port 8080 is closed to the internet. For this one check, open it to your own address, run the check, then close it:

```sh
ip=$(sed -n -E "s/^MY_IP_CIDR=[\"']?([0-9./]+).*/\\1/p" lab.env)
echo $ip
./tf.sh partner apply -var "probe_cidrs=[\"$ip\"]"
./capstone/check.sh
./tf.sh partner apply
```

The last command applies without the variable and closes the port again. `echo $ip` must show your address with its mask, for example `203.0.113.7/32`. Until you open it, `check.sh` reports `COULD NOT CHECK B reaches A` and exits 3, which is not a pass.

## Expected output shapes (not exact values)

- A passing run prints one `PASS` line per item (every contract output, the targets, the ECS service, the scaling target, the ALB, the front door, B reaches A) and ends `RESULT: PASS (exit 0): Part 1 complete`.
- A failing item prints `FAIL`, the item, and what to look at, for example `FAIL            WAF blocks a test request: HTTP 200 for a request with <script> in the query (wanted 403)...`. `COULD NOT CHECK` lines say which call failed.
- `./fault.sh random --days 2-8` prints that a change is active, and never the number.

## If something fails

| You see | Look at |
|---|---|
| `FAIL output service.X: no output "X" block` | the output must be declared in a `.tf` file of that root, with exactly that name |
| `FAIL output ...: declared but null, empty or absent` | the layer is not applied, or the resource behind it does not exist |
| `COULD NOT CHECK output ...: terraform output -json failed` | the root has no state or is not initialised: run `./tf.sh LAYER plan` once |
| `healthy targets: 0 healthy` | `describe-target-health` reason codes, the health path and the task security group |
| `distribution deployed: status is InProgress` | wait and rerun: a distribution can take several minutes |
| `COULD NOT CHECK direct ALB access refused: could not resolve` | your resolver drops private answers: try another network. Not a pass |
| `COULD NOT CHECK B reaches A: could not reach the partner task` | open the port as above |
| `up.sh` warns about a fault drill | `./fault.sh restore`, then rerun |
| `random` says no change fits | `check.sh`: the stack lacks something a fault needs |

## If Part 1 overruns (recorded as a partial pass)

Work in this order, and do not skip the check in step 3.

Expect a long wait: the reference build creates a new distribution and a VPC origin (each can take up to 15 minutes), and destroying yours first takes a similar time. Switch time does not count.

1. Stop the clock for Part 1. Write down which checks are red. Do not touch Part 2's clock yet.
2. Destroy **your own** stack, in the order of [`teardown.md`](teardown.md) steps 1 and 2 (xacct, partner, edge, service).
3. Run the proof in step 3 of [`teardown.md`](teardown.md). Every line must read `0 resources` or `no state file`; anything else means do not continue.

4. Only then build the reference layers under the **same** `NAME_PREFIX`. `base` cannot be rebuilt under another prefix, and destroying first removes the name collision that a second prefix would have avoided:

```sh
unset LAYERS_DIR
./up.sh day8
./tf.sh edge apply -var origin_mode=vpc_origin -var enable_waf=true -var waf_mode=block
./tf.sh xacct apply -var enable_peering=true
```

The partner service now comes from the reference service layer instead of the partner root; that is why step 3 must come out clean for the partner root first. On the reference stack run the checker as `LAYERS_DIR=$PWD/layers ./capstone/check.sh` (its default is your own, destroyed, stack); to open the partner task for its B check use `./tf.sh service apply -var enable_probe=true` and close it with `./tf.sh service apply`, never `tf.sh partner apply`. Switch time does not count. Part 2 and Part 3 then run as written, with `LAYERS_DIR` unset: `fault.sh` finds the reference stack by itself. Record the result as a partial pass and, from the red checks, the days to repeat (the table at the end of [`teardown.md`](teardown.md)).

## If account B is off

`ENABLE_ACCOUNT_B=false`: `./up.sh day9` builds base only. Build the service and edge roots; skip xacct. `check.sh` exits 4 with `REHEARSAL`: the account A checks ran, the B checks were skipped. Part 2 with `./fault.sh random --days 2-6`, Part 3 as written. Write "rehearsal, not a pass".

Answers and the reference design are in `SOLUTION.md`, which is for after the capstone. Cleanup: [`teardown.md`](teardown.md).
