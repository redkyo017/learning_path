# Day 3 solutions

Read after you tried. Blind-fault explanations live in `faults/SOLUTION.md` (use `./fault.sh reveal`). Rows marked **inference** or **check** were not observed by the author; replace them with what you saw.

## Predictions

1. Model (unmeasured, **check**): quota 25 ms per 100 ms period; a 300 ms request runs for 3 periods; busy share of periods is about 1 - e^(-c) with c = rps per task x 0.3. 8 rps on 2 tasks: c = 1.2, about 70 %. Expect roughly 70 to 100 % at 2 tasks. Your measured CPU decides whether the model holds.
2. 100 per target per minute is 1.67 per second; 8 / 1.67 = 4.8, so 5 by arithmetic. For the CPU policy expect a first step to 3 or 4; the end can be anywhere from 3 to 6 depending on pacing, routing and how many steps fit. No ordering between the policies is claimed.
3. Slower than it came. Scale-in is conservative on purpose: it waits for the metric to be well below target (usually more than 10 % lower), so a brief dip does not remove capacity just before the next burst.
4. No: Application Auto Scaling turns scale-in off while an ECS deployment runs; scale-out continues.
5. The test listener (port 9001 here) forwards to green. Blue is kept through the bake time and ECS terminates it after the bake.
6. The live tasks may be in green while ROLLING registers in blue; the production rule may be green 100 / blue 0. Expect a 503 (**inference**). Run `check-live-blue.sh` first.

## The two live policies (shape of the answer)

| Policy | What you should see | If you do not |
|---|---|---|
| `cpu` | desired count rises minutes after the ramp starts (a 60-second metric needs time to be alarmed; AWS's first-trigger figure of 363 s, from a different test, added to the estimated crossing at about 1:32 gives about 7:35 into the run, an estimate); first step to 3 or 4; the end is anywhere from 3 to 6 | CPU far below the model at 2 tasks: write the real figure and fix the model; the policy never scales if CPU stays under 50 % |
| `requests` | rises on request rate within a few minutes; 5 by arithmetic | the policy was not created: read the error (a precondition rules out BLUE_GREEN) |
| `cpu_highres` (optional) | first scale-out earlier than `cpu`; CPU series with 3 datapoints a minute at `--period 20` | apply rejects the type, or no datapoints: **check**; read `highres check` first |

Do not call a winner from one run: CloudWatch is noisy. A decision paragraph that names its load profile and the condition that flips it is the answer. A reasonable one: choose `requests` or `cpu` by where the bottleneck is (Exercise 2), and add 20 s only when the first minutes of a spike hurt users.

## Blue/green

| Step | Expected | Check |
|---|---|---|
| plan for the strategy change | test listener, test rule and SG rule on 9001 added; the production rule's action not changed (ignored); service updated | whether the strategy flip is rejected together with the test rule (**check**) |
| the step 5 apply | starts a deployment (the load balancer settings of the service change); with a 1-minute bake it ends in a few minutes; green is probably live after it (inference) | write the weights you saw |
| `check-live-blue.sh` right after | refuses if green is live | `svc.sh redeploy` once or twice until it passes |
| `status` before the v2 deployment | blue 100 / green 0; `SAFE TO DEPLOY: yes` | |
| `poll` during v2 | 9001 answers the new version only for the seconds between green healthy and the shift (no gate: no lifecycle hook) | the window can be a few seconds; say what you caught |
| after the shift | 80 answers the new version | k6 should still report `not 200: 0` |
| `rollback` in the 10-minute bake | status `ROLLBACK_*` then success; blue 100 again; production answers the old version | after the bake there is nothing to roll back to (**check**) |
| next plan | proposes a task definition and a deployment (Terraform state names the new tag, ECS rolled back outside it) | **check** what you see |
| `out/image_tag` set to the old tag, `./up.sh day3` | one rolling deployment back to the old tag, `check-live-blue.sh` passes first | |
| `-var scaling_mode=requests` with BLUE_GREEN | plan fails: "scaling_mode = requests is not supported with deployment_strategy = BLUE_GREEN ..." | |
| optional alarm run | ALARM after two periods above 10; rollback if ECS honours the alarm for native blue/green (**check**); if not, `rollback` by hand | an alarm already in ALARM at the start is ignored |

## Exercises

1. Expected: roughly 70 to 100 % at 2 tasks, first step to 3 or 4, request policy 5. Your numbers decide; explain each gap with a named cause (quota model, regular pacing, uneven routing, rounding up, cooldowns, how many steps fit).
2. `KIND=slow`: CPU stays low and `cpu` does not scale; `requests` scales. The signal must track the real bottleneck.
3. Bake of at least the alarm's two minutes plus slack, so 5 to 10 minutes; 30 minutes doubles tasks for half an hour and delays blue's cleanup. After the bake, rollback is a new deployment of the old tag.
4. Run `check-live-blue.sh`; if green is live, deploy once more under blue/green until blue is live, then switch; skipping gives a 503 window.

## Decision template, filled example (invented numbers, shape only)

| Policy | Minutes to first scale-out | Tasks at the end of the hold | CPU % at 2 tasks | Failed % |
|---|---|---|---|---|
| cpu | 7 | 4 | 85 | 0 |
| requests | 4 | 5 | 85 | 0 |

"Choose `requests` for this app: it reacts to the load users create sooner. Choose `cpu` if you want the count to follow the CPU you pay for. Choose the 20-second policy instead if spikes arrive faster than 5 minutes and users notice. Next measure: errors in the first 3 minutes of the spike (`spike.js`)."
