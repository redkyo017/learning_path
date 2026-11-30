# Day 5 teardown

The web ACL is the only hourly charge this layer adds. Remove it the same day.

Always, first, from the repository root:

```sh
cd aws_devops_sre/operator/labs
```

Then, only if they apply: exercise 3's edit to `waf.tf` is still there (`git checkout` drops any edit to that file), and a fault is still active:

```sh
git checkout -- layers/edge/waf.tf
./fault.sh restore
```

Then, always:

```sh
./down.sh
./verify-teardown.sh --allow-edge
```

- `down.sh` asks once, applies the edge layer with `origin_mode=none` and `enable_waf=false`, then destroys `service`. In that edge apply the distribution is updated to drop the web ACL first (`create_before_destroy` on the ACL makes the delete wait for the distribution update), then the web ACL, its logging configuration and the `aws-waf-logs-opslab-edge` log group are deleted. The distribution stays on purpose. Expect several minutes for the distribution update.
- `./tf.sh edge plan` afterwards (with `-var origin_mode=none`) should list no web ACL.
- `--allow-edge` accepts, in account A, CloudFront distributions, ACM certificates, WAF log groups and the base layer. A **web ACL** is not on that list: a web ACL left in us-east-1 is a leftover and `verify-teardown.sh` should report it. If it does, run `./down.sh` again; if the distribution still points at it, that is what the second run fixes.
- `down.sh` and `verify-teardown.sh` warn when a fault record exists in `STATE_DIR`: run `./fault.sh restore` first. Safe to rerun after an interruption.

## Cost of forgetting

- Through 2027-01-31: web ACL $5 per month and $1 per rule per month (a rule group counts as a rule), prorated hourly: this layer is about $8 per month, about $0.011 per hour, $9 with the exception rule. From 2027-02-01: $0.01 per protected resource-hour; web ACLs and rules are free ([pricing](https://aws.amazon.com/waf/pricing/)). The CLOUDFRONT-scope rate before 2027 is not on that page: check.
- Requests: $0.60 per million. Logs: CloudWatch Logs charges on top (one-day retention), until the log group is deleted.

## Full removal (end of the track)

```sh
./down.sh --all
./verify-teardown.sh
```

The second command must end without `LEFTOVER` lines; a line saying it could not check something is a failure, not a pass.
