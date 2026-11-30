# Day 2 teardown

Order matters: remove any blind change first, then the stack, then check.

```sh
cd aws_devops_sre/operator/labs
./fault.sh restore
./down.sh
./verify-teardown.sh --allow-edge
rm -rf out/alb-logs out/day03
rm -f out/k6-*.txt out/service.local.tfvars
```

- `fault.sh restore` says "Nothing to restore" when no change is active; run it anyway. A fault 04 you ran by number is put back with `bash faults/04.sh restore`.
- `down.sh` asks once and removes the service layer: ALB, ECS service and cluster, target groups, alarms, log bucket (emptied by Terraform) and log groups. `base` stays on purpose (about $0).
- `verify-teardown.sh --allow-edge` must end with a `CLEAN` line in account A (it names account B as not checked while B is off). Any LEFTOVER ALB, ECS cluster, security group or bucket with your prefix means run `./down.sh` again.
- If you continue to Day 3 within the hour you may skip `down.sh`; a service left up costs about $0.08 an hour.
- Safe to repeat: every line above can be run again after an interruption.
