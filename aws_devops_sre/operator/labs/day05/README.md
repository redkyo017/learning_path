# Day 5 lab: WAF on CloudFront

Read [`../../content/day05.md`](../../content/day05.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed. A domain is optional.
Time: lab steps about 55 minutes, exercises 35, blind fault 25. Needs the image from Day 2 (`./build-push.sh`).

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `waf-probe.sh status` | web ACL rules (priority, action, group override, per-rule override count), attached to the distribution or not, log destination | no (get calls) |
| `waf-probe.sh logs [N\|raw]` | newest WAF log records, one line each, or the newest one whole | no (describe/get calls on the us-east-1 log group) |
| `waf-probe.sh names` | rule names in `layers/edge/waf.tf` against `DescribeManagedRuleGroup` for both groups | no |
| `waf-probe.sh send ok\|xss\|log4j\|nouseragent` | one HTTP request to your distribution | traffic only |
| `waf-probe.sh send body PATH [KB]` | POST of KB kilobytes (1 to 15, default 12) | traffic only |
| `waf-probe.sh send flood [N]` | N GET requests (1 to 400, default 400), status code counts | traffic only |

Everything else is the layers: `./up.sh day5`, `./tf.sh edge ...`, `./fault.sh`. Day 4's `./day04/edge-probe.sh wait` waits for the distribution.

## Steps (short form; the day file has the questions)

1. `./doctor.sh`, `./up.sh day5` (three prompts), `./day04/edge-probe.sh wait`, `./day05/waf-probe.sh status` (must say "attached").
2. `send ok`, then `logs 5` until a record arrives; note the delay; `logs raw` once.
3. `send xss`, `send log4j`, `send nouseragent`, `send body /nocache 12`, `send body /echo 12`, then `logs 20`. Exercise 1.
4. `./day04/edge-probe.sh headers /cache/7 3`, `logs 6`; then `send flood 400`, `logs 100`.
5. `./tf.sh edge plan -var waf_mode=block`, then `./tf.sh edge apply -var waf_mode=block`; wait two minutes; repeat step 3.
   Exercise 2: `-var waf_mode=block -var exception_enabled=true` on both the plan and the apply.
6. `send flood 400` in Block mode (rerun within a minute if no 403); `status`. Exercise 4 on paper while the 403s clear, then exercise 3 (it runs two edge applies and two plans: `names`, edit, plan, apply, wait two minutes, send, `names`, `git checkout`, apply, plan).
7. `./up.sh day5`, `./fault.sh random --days 5-5`; diagnose; `./fault.sh restore`; `./fault.sh reveal`.

A `-var` lasts for that one `./tf.sh` call. The next call without it (and `./up.sh day5`) returns to the day's table: Count mode, no exception.

## Expected output shapes (not exact values)

- `status`: `web ACL opslab-edge: capacity ..., default action Allow`; rules 10 `rate-per-ip` (action Count in Count mode, Block in Block mode), 20 and 30 with `group_override=None` and a count of per-rule overrides (all rules in Count mode; none for rule 20 and only the body rule for rule 30 in Block mode with the exception on); `attached: ...`; a log destination ending `aws-waf-logs-opslab-edge`.
- `send body /echo 12`: `405` in Count mode (the web ACL let it through, the app answers GET only), `403` in Block mode without the exception, `405` with it.
- `send body /nocache 12` with the exception on: `403` (rule 40).
- `logs`: one line per record: time, `ALLOW` or `BLOCK`, client address, method and path, `terminating=`, `group-rule=`, `counted=`, `labels=`. In Count mode `terminating=Default_Action` is what you can expect for allowed requests (record what you see).
- `send flood 400`: Count mode, all `200`. Block mode, `200` first, then `403` once WAF has noticed the rate: approximately every 10 seconds ([knowledge centre](https://repost.aws/knowledge-center/waf-rate-based-rule-not-blocking)), usually under 30 seconds and up to several minutes ([caveats](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based-caveats.html)). With no 403, run it again within a minute.
- `names`: `identical` twice when `waf.tf` is current; otherwise the two lists of differences and exit 1.

## If something fails

| You see | Look at |
|---|---|
| `edge output 'web_acl_id' is null` | `./up.sh day5` did not finish, or the edge layer is in another day's state (day 4 and 6 have WAF off) |
| `NOT ATTACHED` | the distribution update did not finish: `./day04/edge-probe.sh wait`, then `status` again |
| `no log stream yet` for a long time | the log group name (`aws-waf-logs-opslab-edge`) and Region (us-east-1) are fixed by the layer; look at `status`'s log destination; check the 10-policy account limit for CloudWatch Logs resource policies in us-east-1 |
| the apply fails on the logging configuration with a resource-policy error | count the account's CloudWatch Logs resource policies in us-east-1 (limit 10 per Region): `aws logs describe-resource-policies` with your profile |
| `plan` shows a replacement of the web ACL | stop; its name is fixed and a replacement under `create_before_destroy` would collide (edge README) |
| every request answers 403 | `status` and `logs 5`: read the terminating rule before you change anything |
| `COULD NOT READ` | the profile lacks a permission; the helper exits 1 on purpose |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
