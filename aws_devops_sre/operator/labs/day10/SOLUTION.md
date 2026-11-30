# Day 10 solutions

Open this file only after you wrote your own answers. Everything marked "expected" is **expected, unverified**: it was reasoned from the documentation and the manifests, not observed on a cluster. Where your run differs, your run is the evidence; note the difference.

## Predictions

1. Argo CD shows the Application `OutOfSync`, health `Missing`. The namespace `opslab` does not exist yet and nothing is deployed, because sync is manual: Argo CD compares, it does not apply. (The Application lists `CreateNamespace=true`, but Argo CD does not copy `syncOptions` into an operation created with kubectl, so the helper puts the option inside the operation it patches; automated syncs do copy it. [Page](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-kubectl/), re-read 2026-11-30.)
2. No. Git changed; the cluster did not. Argo CD notices on its next poll of the repository (the auto-sync page gives 120 seconds plus up to 60 seconds of jitter) or when you press Refresh. It then shows `OutOfSync`. With manual sync it waits for you.
3. With `selfHeal` on, Argo CD reverts the live change: the Deployment goes back to what git says, within seconds (the docs: 5 seconds). Git is unchanged all along. With `automated` but selfHeal off, the live change would stand and the Application would show `OutOfSync` until the next sync caused by a git change.
4. Live count 1, Application `OutOfSync` (automated sync does not repair drift unless self-heal is on; it syncs when git changes).
5. Pods stay `Ready`: the pod readiness and liveness probes use `/healthz`, which does not look at `READY`. The app answers 503 on `/readyz`; the blackbox probe asks `/readyz`, so `probe_success` is 0, and after the rule's `for: 1m` the alert fires. Three different questions: is the process alive, should the Service send it traffic, is the user-facing check passing.
6. Prune off: the object stays in the cluster, is no longer in git, and Argo CD reports the Application `OutOfSync` because that object needs pruning (expected, unverified; the word "orphaned" means something else in Argo CD). Prune on: the sync deletes it. This lab sets `prune: true` in step 7.
7. You delete `probe.yaml` from git and push, with prune on and automated sync on. The sync deletes the Probe object, the target leaves the Prometheus Targets page, and the `OpslabAppNotReady` alert disappears with it: an alert whose data is gone is not firing, which is a way to lose an alert silently. That is why deleting monitoring objects belongs in review.

## Step 6 - how long did the poll take?

Expected: between a few seconds (you pressed Refresh) and about three minutes (nothing pressed). Write your number next to it; "about 3 minutes" is the documented ceiling for the default, not a measurement.

## Step 7 - what the history shows

Expected: a sync entry triggered automatically after the live change, with the same revision as before. If self-heal did nothing, check that the patch took: `kubectl --context kind-opslab-gitops -n argocd get application opslab-app -o yaml` and look for `selfHeal: true` under `syncPolicy`.

## Step 8 - why pods are Ready while the alert fires

The readiness probe of the pod is `/healthz`; the alert's probe is `/readyz`. They are different endpoints on purpose: the app can be alive and still report "not ready" to the user-facing check. In the AWS lab (Day 2) the ALB health check path is `/readyz`, so the same state there would take the task out of rotation; in this cluster the Service keeps sending traffic, and only the alert tells you. That difference is the lesson: alerts need an owner who decides what "not ready" means.

## Step 9 - blind step: the four drills and how each shows

The helper picks one at random, and only starts if automated sync is off and the Application is `Synced` and `Healthy`. Each is a change made directly in the cluster, not in git.

| Drill | What you see |
|---|---|
| Replicas set to 0 | Application `OutOfSync` (the Deployment's replicas differ); no pods; alert `OpslabAppReplicasLow` fires after its `for`; the probe fails too, because the Service has no endpoints |
| Image tag changed to one that does not exist | Application `OutOfSync`; new pods in `ErrImagePull` / `ImagePullBackOff` (the old pods keep running for a rolling update); `kubectl describe pod` names the image |
| Service selector changed | Application `OutOfSync` on the Service; pods all Ready; the Service has no endpoints, so the probe fails and `OpslabAppNotReady` fires |
| `READY` set to false | Application `OutOfSync` on the Deployment (env differs); pods roll and stay Ready; `/readyz` answers 503; the same alert fires |

The fix in git terms is the same for all four: git is right, the live object is wrong. Compare with the diff in the Argo CD UI (or `kubectl diff`), then sync (`./day10/gitops.sh drill restore` does a forced sync). If the repository itself were wrong, you would fix it with a commit, never by editing the live object.

## Exercise answers beyond the sketches

- **Exercise 1:** the manifest diff must name the object and the field (for example `Deployment/opslab-app spec.replicas`), the sync status, and the health status separately. `OutOfSync` and `Healthy` can both be true at once.
- **Exercise 2:** a webhook removes the wait of polling; in this lab it is not possible because the cluster has no public address (a laptop behind NAT cannot receive a call from GitHub). That is a reason to keep the poll in a local lab, not a general advice.
- **Exercise 3:** the alert's `for: 1m` plus the scrape interval (15 s) plus the evaluation interval: expect pending after one failed scrape and firing about a minute later, counted from the pod roll that follows your manual sync. Measure it.
- **Exercise 4:** `ruleSelectorNilUsesHelmValues: false` and `probeSelectorNilUsesHelmValues: false` in `monitoring-values.yaml` tell the operator to pick up rules and probes without the chart's release label. Without them the Probe and the PrometheusRule are applied by Argo CD, exist in the cluster, and are never read by Prometheus: nothing fires and the targets page is empty.

## Spaced review, item 4 (link to today)

The AWS ALB (Day 2) and the Kubernetes Service both use a health endpoint, but they act on it differently: the ALB removes the target and the Service removes the pod from its endpoints only on the **readiness** probe. Here the readiness probe is `/healthz`, so a failing `/readyz` removes nothing; only the alert reports it.

## Spaced review, items 1 to 3 (model answers; your Day 2, 3 and 9 notes win)

1. **Day 2, ALB marks a target unhealthy.** (a) The target's health reason in the target group (it names timeout, bad status or failed connection). (b) The path and port the health check uses against what the app answers (`/readyz`, port 8080). (c) The task's security group admits the ALB's group on that port. Then the task's own logs.
2. **Day 3, rolling versus blue/green.** Rolling replaces tasks in place inside one target group; old tasks drain as new ones pass health. Blue/green starts the new tasks beside the old ones, tests them on a separate listener rule, then shifts traffic and keeps the old ones for rollback. Proof of safety: the test rule answers the right version, and the deployment alarms and error rate stay quiet during and after the shift.
3. **Day 9, which layer first.** Start from the symptom's hop (client, edge, ALB, task) and read the evidence of the nearest hop before touching a deeper layer; the order your own capstone notes recorded is the answer.
4. See "Spaced review, item 4" above.
