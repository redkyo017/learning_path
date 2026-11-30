# Day 9 capstone teardown

Order matters. Your own stack goes first, in the order that works: the cross-account connection (xacct), then the partner service in account B, then the edge (distribution, VPC origin and web ACL), then the service (its ALB). Account B resources are destroyed while `ENABLE_ACCOUNT_B` is still `true`; never flip it to `false` first, because the partner state would be stranded in an account the scripts no longer look at.

`./down.sh` is not used for your own roots: it applies edge variables that your roots do not declare. It is used at the end, for what the reference layers hold and for base.

## 1. Put back any fault

```sh
cd aws_devops_sre/operator/labs
export LAYERS_DIR=$PWD/capstone/work
./fault.sh restore
```

`./fault.sh restore` is safe when no fault is active. `LAYERS_DIR` comes first because a fault that replaced an object is looked up through your stack's outputs. If restore refuses after you fixed a fault another way, `./fault.sh forget` drops the record and touches nothing in AWS.

## 2. Destroy your own stack, in this order

```sh
./tf.sh xacct destroy
./tf.sh partner destroy
./tf.sh edge destroy
./tf.sh service destroy
```

Each asks for confirmation. Read each plan: it must list only things this lab built. A step that stops on an error is rerun after you read the error; a half-finished destroy is safe to repeat.

- `partner destroy` removes the NLB, the task and the cluster in account B. It is a root in `capstone/partner`, but `tf.sh` still needs the `LAYERS_DIR` export from step 1 for it while `capstone/work` holds resources.
- `edge destroy` removes the distribution, the VPC origin and the web ACL in us-east-1.
- `service destroy` empties nothing for you: the access-log bucket must have been built with `force_destroy`, because AWS writes a test object into it ([guide](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html)). If the destroy stops on a non-empty bucket, empty the bucket in the console (its empty-bucket action) and rerun `service destroy`; add `force_destroy` to your root for next time.
- If `service destroy` refuses because something is still attached to the ALB, an earlier step did not finish: read its error and rerun that step.

## 3. Prove your own roots are empty

```sh
for d in capstone/work/xacct capstone/work/edge capstone/work/service; do if [ -f $d/terraform.tfstate ]; then echo "$d: $(jq '.resources | length' $d/terraform.tfstate) resources"; else echo "$d: no state file"; fi; done
echo "capstone/partner: $(jq '.resources | length' capstone/partner/terraform.tfstate) resources"
```

The first three lines must read `0 resources` or `no state file` (nothing was ever applied there, or you mistyped the directory: check the name in the line). The partner line must read `0 resources` (a partner that was built and destroyed leaves a state file; with account B off it never existed, and an error there is fine). A number above 0, a line with no number, or any error text means you cannot say the root is empty: go back to step 2 and read the error. Only after four clean lines, continue. This is the same proof the overrun path needs before it builds the reference stack.

## 4. Everything else

`down.sh` refuses while any state in `capstone/work` still holds resources, with or without the export; step 3 is what lets it run.

```sh
unset LAYERS_DIR
./down.sh --all
./verify-teardown.sh
```

`down.sh --all` finds nothing to remove in xacct, partner, edge or service if you did steps 2 and 3 (a layer with no state is "already down"), then removes base. If you took the overrun path it also removes the reference stack: xacct, the edge back to `origin_mode=none`, then the service and the partner service it holds, then edge and base.

- The last command must end with a line starting `CLEAN:` and list no `LEFTOVER` in **both accounts and both Regions** (ap-southeast-1 and us-east-1). If it says it could not check something, that is a failure, not a pass: fix the access or the call it names, and rerun.
- With `ENABLE_ACCOUNT_B=false` the line reads `CLEAN for account A: ... account B was NOT checked`, which says nothing about B, and the script fails if any state still holds B resources.
- Your files in `capstone/work/` and your written answers stay on your disk. They hold no secrets; the state files do hold resource IDs, so do not commit them.

## Cost of leaving things up

README price table, ap-southeast-1 (AWS public price list published 2026-11-18 to 25). The base capstone stack is about $0.12 an hour. A forgotten Transit Gateway with two attachments adds $0.14 an hour, about $102 a month; PrivateLink both ways adds about $0.077 an hour; the web ACL costs about $0.011 an hour until 2027-01-31 and $0.01 per protected resource-hour from 2027-02-01. `./day07/cost.sh 730 20` prints the monthly figures. A running budget alert at $10 and $15 is your net, not your plan.

## Days to repeat from what failed in Part 1

| Check line that was red | Repeat |
|---|---|
| `output ...` (declared, null) | Days 1 and 2: outputs and layer structure |
| `healthy targets`, `ECS service steady`, `service shape`, `container named app`, `task security group` | Day 2: target health, 502/503/504, rolling deploy |
| `scaling target`, `scaling policy` | Day 3: scaling policies and the scalable target |
| `distribution deployed`, `distribution domain`, `distribution comment`, `cache policy` | Day 4: distributions and cache policies |
| `WAF attached`, `WAF rules`, `WAF blocks a test request` | Day 5: WAF, count then block |
| `ALB ...`, `listener ...`, `production rule`, `VPC origin ...`, `direct ALB access refused` | Day 6: origin lockdown (and Day 2 for the listener and rule) |
| `connection type`, `connection_id`, `B route to A`, `partner_sg_id`, `partner NLB admits`, `A reaches B`, `B reaches A` | Days 7 and 8: routed and service-level connections, the ladder |
