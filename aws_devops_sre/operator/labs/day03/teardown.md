# Day 3 teardown

Order matters: remove any blind change, make blue live, then the stack, then check. If a blue/green deployment is stuck in a stage, run `./day03/bluegreen.sh rollback` (it calls `stop-service-deployment`) and wait for it before `./down.sh`: a delete during a stuck deployment may wait or be refused.

```sh
cd aws_devops_sre/operator/labs
./fault.sh restore
./layers/service/check-live-blue.sh
rm -f out/service.local.tfvars
./down.sh
./verify-teardown.sh --allow-edge
rm -rf out/day03
rm -f out/k6-*.txt
```

- `check-live-blue.sh` is read-only and fails if a deployment is running or green is live. `down.sh` removes the service whatever it says, but a failing check tells you something is still moving: wait for it first.
- Delete `out/service.local.tfvars` (it holds `deployment_strategy` and `scaling_mode`) so a later `./up.sh dayN` starts from the day table.
- `down.sh` asks once and removes the service layer (ALB, tasks, target groups, alarms, scaling policies and target, the 20-second monitoring setting with the service). `base` stays on purpose.
- The `d3-v2-HHMM` image stays in ECR with `base` (cost about $0; removed by `./down.sh --all` at the end of the track).
- `verify-teardown.sh --allow-edge` must end with a `CLEAN` line for account A. Any LEFTOVER with your prefix: run `./down.sh` again.
- Every line is safe to repeat. If you continue to Day 4 today, keep the stack and run `./up.sh day4` (it needs blue live and rolls back to a rolling strategy).
