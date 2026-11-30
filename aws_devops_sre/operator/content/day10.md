# Day 10 — Optional: GitOps and metrics on a local cluster

Time: 180 minutes (limit 180). Local only: no AWS account, no AWS call, nothing that costs money. Start lab step 1 first (the downloads are the slow part), do the spaced review while they run, then read the concepts.

| Block | Min |
|---|---|
| Spaced review (while step 1 downloads) | 15 |
| Concepts (this file) | 30 |
| Lab steps 1 to 4 (10 + 5 + 10 + 15: cluster, Argo CD, monitoring, your repository and the Application) | 40 |
| Lab steps 5 to 8 (5 + 10 + 10 + 15: evidence, change through git, self-heal, the alert) | 40 |
| Exercises 1 to 4 | 20 |
| Blind step (step 9) | 25 |
| Teardown and self-check | 10 |

**Honesty note.** The author wrote the helper script, the manifests and the tests, and ran the tests against stub tools only. Nothing in this day was run against Docker, kind, Helm, Argo CD, Prometheus or Grafana. Every observed output below is marked "expected, unverified". Your terminal is the evidence; write down each place it differs.

This day is optional. It exists because Argo CD and Prometheus are common at work even when your own services run on ECS. The Kubernetes basics are in [`k8s_docker_mastery`](../../../k8s_docker_mastery/README.md); this file does not re-teach them.

## Why this matters

On Day 2 you proved a deploy with load and access logs. A cluster team proves it differently: the desired state lives in git, a controller makes the cluster match it, and a difference is a signal, not a surprise. Today you run that loop on your own Mac and see the two failure shapes teams actually hit: someone changes the live object by hand (drift), and a service looks healthy to the platform while failing for users.

The second half is the metrics side. CloudWatch is your tool on AWS; Prometheus and Grafana are what many teams run on clusters, and sometimes beside ECS. You do not need to run them for a living. You need to read a target page, an alert rule and a dashboard query without guessing, and to say what a probe can and cannot tell you.

Cost: zero. Everything runs in Docker on your Mac. The one thing that grows is disk: the node image and the Go build image stay until you remove them.

## Predict first

Write these in a scratch file before you run anything. Answers: [`SOLUTION.md`](../labs/day10/SOLUTION.md), section "Predictions".

1. The Application exists and sync is manual. What does Argo CD show, and does the namespace `opslab` exist?
2. You push `replicas: 3` to git. Is the cluster changed at once? Who notices, and how long can that take?
3. Automated sync and self-heal are on. You run `kubectl scale` to 1 replica. What happens, and what does git say?
4. Automated sync is on, self-heal is off, and you do the same scale. What do you see?
5. You set `READY` to `"false"` in git. Do the pods stay Ready? Does the alert fire? Why do those two answers differ?
6. You remove a file from git. What does the sync do with prune off, and with prune on?
7. You delete `probe.yaml` from git with prune on. What happens to the alert, and why is that a risk?

## Core concepts

### GitOps in one loop

- **Desired state in git, a controller in the cluster.** Argo CD watches a repository path and compares what git says with what the cluster holds. Your repository holds plain manifests (`deployment.yaml`, `service.yaml`, and three monitoring objects). Nothing in the repository is a script.
- **The Application** is itself a Kubernetes object (namespace `argocd`). It names four things: the repository (`repoURL`), the revision (`targetRevision: main`), the path (`opslab`) and the destination (this cluster, namespace `opslab`). The helper writes it for you to `labs/out/day10/application.yaml`; read it.
- **Two statuses, not one.** *Sync status* says whether live equals git (`Synced` or `OutOfSync`). *Health status* says whether the objects work (`Healthy`, `Progressing`, `Degraded`, `Missing`). They move independently: a Deployment can be `Synced` and `Degraded`, or `OutOfSync` and `Healthy`.
- **Manual vs automated sync.** With manual sync Argo CD only reports; you press Sync. With automated sync it applies when git changes. Two switches on top, both in the [auto-sync page](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/): **prune** deletes live objects that are no longer in git, and **self-heal** reverts live changes made outside git (the page gives a 5-second wait).
- **How it learns about a change.** By polling the repository (the same page: every 120 seconds plus up to 60 seconds of jitter) or on a webhook. A laptop cluster cannot receive a webhook from GitHub, so today you rely on polling, the Refresh button, or `gitops.sh sync`.
- **Drift** is the live state differing from git because someone used `kubectl` directly. GitOps does not forbid it; it makes it visible, and with self-heal it undoes it. The fix for a wrong repository is a commit, never an edit of the live object.
- **A sync started with kubectl is not an automated sync.** The helper's `sync` command patches an `operation` into the Application. Argo CD does not copy the Application's `syncOptions` into such an operation, so the helper lists `CreateNamespace=true` inside the operation; automated syncs do copy them ([page](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-kubectl/), re-read 2026-11-30).
- **Install detail.** The Argo CD install manifest needs server-side apply ([getting started](https://argo-cd.readthedocs.io/en/stable/getting_started/)); the helper does that, pinned to v3.6.3. It reads the admin password from the cluster at the moment you ask, so the password never sits in a file.
- **Why a public repository.** Argo CD needs read access to git. A public repository needs no credential, so nothing secret is ever stored in the cluster for this lab. For a private repository you would create a credential in Argo CD; that is outside this day.

The Application the helper writes (copied from `gitops.sh`, which was tested against stubs, not against Argo CD):

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: opslab-app
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/YOU/opslab-gitops
    targetRevision: main
    path: opslab
  destination:
    server: https://kubernetes.default.svc
    namespace: opslab
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
```

There is no `automated` block: that is why sync is manual until step 7 adds one. Read the file top to bottom and name which line answers each of: where from, which version, which folder, where to, how to apply.

### Metrics: Prometheus, the operator and a probe

- **Prometheus pulls.** It scrapes targets on an interval and stores time series. Targets are found by configuration; with the Prometheus Operator (part of kube-prometheus-stack) the configuration comes from Kubernetes objects: a `Probe`, a `ServiceMonitor`, a `PrometheusRule`. Your repository ships a `Probe` and a `PrometheusRule`.
- **Your app has no `/metrics`.** It serves `/healthz`, `/readyz` and a few others, so there is nothing for Prometheus to scrape. The **blackbox exporter** fills the gap: it makes an HTTP request for Prometheus and reports `probe_success` (1 or 0) and `probe_duration_seconds`. It sees what a client sees, not what the process knows about itself.
- **Three questions, three endpoints.** Liveness (`/healthz` in the Deployment): restart me if this fails. Readiness (also `/healthz` here): send me traffic if this passes. The probe in the alert (`/readyz`): is the user-facing check passing? In this manifest they differ on purpose, so a failing `/readyz` raises an alert while the pods stay Ready. On Day 2 the ALB health check was `/readyz`, which removes the target; here nothing is removed. Decide which behaviour you want before you copy a manifest.
- **Alert rules.** `OpslabAppNotReady` is `probe_success == 0` held for `for: 1m`. States: inactive, pending (true but not for long enough), firing. Alertmanager is off in this lab, so the Alerts page is where you read it; in real life the notification route is the other half of the job.
The alert rule in `labs/day10/gitops/opslab/alert-rule.yaml`, the part you read in step 8:

```yaml
- alert: OpslabAppNotReady
  expr: probe_success{instance="http://opslab-app.opslab.svc.cluster.local/readyz"} == 0
  for: 1m
  labels:
    severity: page
```

The `instance` label is the probed URL (expected, unverified: confirm it on the Targets page). If the URL in `probe.yaml` and the string in the rule differ by one character the rule never matches and never fires, which looks exactly like a healthy service.

- **Alertmanager is off here.** The rule fires on the Alerts page and goes nowhere else. A real setup also needs a route, a receiver and someone who owns the page.

- **Why the selectors matter.** The chart by default only picks up rules and probes labelled with its own release. `monitoring-values.yaml` turns that off (`ruleSelectorNilUsesHelmValues: false`, `probeSelectorNilUsesHelmValues: false`). Without it an object can be applied correctly and never be read.
- **Grafana** reads a ConfigMap labelled `grafana_dashboard: "1"` through a sidecar; `searchNamespace: ALL` lets it find yours in `opslab`. The pinned chart's `values.yaml` gives the Prometheus data source the uid `prometheus` ([values](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.2.2/charts/kube-prometheus-stack/values.yaml), read 2026-11-30), which is what the dashboard file assumes; that it works on a live cluster is unverified, and a panel that says "data source not found" is a finding, not an error of yours.
- **Pinned versions** (read 2026-11-29, chart pages re-read at the pinned tags 2026-11-30): Argo CD v3.6.3 ([releases](https://github.com/argoproj/argo-cd/releases/latest)); kube-prometheus-stack chart 94.2.2 with operator v0.95.2 and Prometheus v3.16.0-distroless as the default image in the chart's `values.yaml` ([chart](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.2.2/charts/kube-prometheus-stack/Chart.yaml)); blackbox exporter chart 12.0.0 ([chart](https://github.com/prometheus-community/helm-charts/blob/prometheus-blackbox-exporter-12.0.0/charts/prometheus-blackbox-exporter/Chart.yaml)); kind v0.33.0 with node image Kubernetes v1.37.0 ([kind releases](https://github.com/kubernetes-sigs/kind/releases/latest)). Whether Argo CD v3.6.3 and chart 94.2.2 support Kubernetes 1.37: **check**. The Grafana image bundled with the chart: **check**.

### Back-links into the Kubernetes course

[Day 3](../../../k8s_docker_mastery/content/day03.md) (objects and the reconciliation loop: the same idea one level down, a Deployment controller), [Day 6](../../../k8s_docker_mastery/content/day06.md) (Helm and probes) and [Day 7](../../../k8s_docker_mastery/content/day07.md) (observability and debugging). Read the part you need; do not re-do the labs.

## AWS guidance

None of today's tools is an AWS service, and this track creates no EKS cluster. These are the AWS-side choices to know when the same ideas come up at work.

### Recommendations

1. **On ECS, start with Container Insights metrics in CloudWatch before building a Prometheus stack.** The metric list for ECS is in the [Container Insights reference](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Container-Insights-metrics-ECS.html); read it before you decide what is missing.
2. **If you run Prometheus and want it without operating storage, send it to Amazon Managed Service for Prometheus with remote write**, and price it by ingested samples first ([features](https://aws.amazon.com/prometheus/features/), [pricing](https://aws.amazon.com/prometheus/pricing/); the sample price for ap-southeast-1: check, not read).
3. **On EKS, check the managed Argo CD capability before you install and patch Argo CD yourself.** It is listed among EKS Capabilities and works with CodeConnections ([EKS user guide, Argo CD](https://docs.aws.amazon.com/eks/latest/userguide/argocd.html)). This course creates no EKS cluster, so it is reading only.
4. **Alert on what a user sees, and say which probe answers it.** Keep one health path for "is it alive" and one for "is it ready", and know what each consumer (ALB, Service, alert) does with its answer. The ALB side is [Day 2](day02.md).

### Use cases

- **A platform team on EKS keeps every service's manifests in git and lets Argo CD reconcile them**, so a hand edit shows up as drift ([Argo CD on EKS](https://docs.aws.amazon.com/eks/latest/userguide/argocd.html)). That is the Application you build today, locally.
- **An ECS team wants request-level graphs and a paging rule without owning a time-series database**: Container Insights for the platform metrics, and remote write to a managed Prometheus only for custom series ([features](https://aws.amazon.com/prometheus/features/)).
- **A team inherits a Prometheus alert it did not write** and needs to read its expression, its `for` and its labels before deciding whether it is noise ([Container Insights metrics](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Container-Insights-metrics-ECS.html) shows the CloudWatch equivalents to compare against).

### Practice

- [Argo CD getting started](https://argo-cd.readthedocs.io/en/stable/getting_started/): the install and the first Application, as in steps 2 and 4.
- [Argo CD automated sync](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/): prune, self-heal and polling, as in steps 6 and 7.
- [kube-prometheus-stack chart](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.2.2/charts/kube-prometheus-stack/Chart.yaml): the values you changed in step 3, in `values.yaml` next to it.
- No AWS workshop for this day was looked up (check).

## Evidence map

| Hop or question | Evidence | Command or page |
|---|---|---|
| Does Argo CD think git and the cluster agree? | sync and health status, revision | `./day10/gitops.sh status`, the Application page in the UI |
| What exactly differs? | the diff of one object | Application page, Diff view |
| Are the pods up and Ready? | pod list and restarts | `./day10/gitops.sh status` |
| Is Prometheus scraping the probe? | target state `UP` or `DOWN` | Prometheus, Status, Targets |
| Is the alert pending or firing? | rule state and the expression result | Prometheus, Alerts |
| What does the probe see? | `probe_success`, `probe_duration_seconds` | Prometheus query box; Grafana dashboard `opslab-app` |
| Was the live object changed outside git? | drift on one field | UI diff after Refresh |
| What did I do to the repository? | local commit list | `git log --oneline` in `labs/out/day10/gitops-repo` |

## Lab

Full text, expected output and fixes: [`labs/day10/README.md`](../labs/day10/README.md). Answers: [`labs/day10/SOLUTION.md`](../labs/day10/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`. All commands name the context `kind-opslab-gitops`; the helper refuses any cluster name that does not start with `opslab-`.

### Steps 1 to 3 - cluster, Argo CD, monitoring (25 min, start first)

```sh
cd aws_devops_sre/operator/labs
brew install kind helm
./day10/gitops.sh check
./day10/gitops.sh cluster
./day10/gitops.sh argocd
./day10/gitops.sh monitoring
```

Read each `OK:` line. Expected (unverified): `check`, `cluster`, `argocd` and `monitoring` each end with `OK:`. A failure names the step; rerun that one command. They are safe to repeat, with one exception: if `cluster` was interrupted, run `./day10/gitops.sh down` first and start again. While it runs, do the spaced review.

### Step 4 - your repository and the Application (15 min)

```sh
./day10/gitops.sh repo
```

Create an empty public repository on your own GitHub account, run the two git commands the helper printed (remote add, push), then:

```sh
./day10/gitops.sh app https://github.com/YOU/opslab-gitops
./day10/gitops.sh status
./day10/gitops.sh sync
```

Before the sync, write what the status says and why. After it, expected (unverified): `Synced`, `Healthy`, two pods.

### Step 5 - read the evidence (5 min)

Open Prometheus (`./day10/gitops.sh forward prometheus`, one terminal tab) and read Targets and Alerts; open Grafana (`forward grafana`, login from `./day10/gitops.sh password grafana`) and find the dashboard `opslab-app`. Write which panels show data.

### Step 6 - change through git (10 min)

Edit `replicas` in your clone, commit, push, and measure how long until Argo CD says `OutOfSync`. Then sync.

### Step 7 - self-heal (10 min)

Turn on automated sync with prune and self-heal (one `kubectl patch`, exact command in the lab README), then `kubectl scale` the Deployment to 1 replica and watch it return to three. Then turn automated sync off again (the next command in the README): the blind step needs drift to stay visible, and `drill inject` refuses while self-heal is on.

### Step 8 - make the alert fire (15 min)

Set `READY` to `"false"` in git and push. Automated sync is off since step 7, so wait until `./day10/gitops.sh status` shows `OutOfSync` (or press Refresh), then run `./day10/gitops.sh sync` and note the time. Watch `OpslabAppNotReady` go pending and firing, and note that the pods stay Ready. Then restore the value, push, wait for `OutOfSync` again, run `./day10/gitops.sh sync` again and watch the alert clear. `status` must show `Synced` and `Healthy` before step 9; numbered sub-steps are in the lab README.

### Step 9 - blind step (25 min)

```sh
./day10/gitops.sh drill inject
```

One change was made directly in the cluster. Find it and name it from Argo CD, kubectl and the dashboard, write the fix in git terms, then `drill reveal`, `drill restore` and `status`. Answers: [`SOLUTION.md`](../labs/day10/SOLUTION.md), "Step 9".

## Exercises

### Exercise 1 — Read the status words

After step 6 (before you press Sync) your Application shows `OutOfSync` and `Healthy`. Say what each word is about, which object it names, and what you do next. Then say what the pair `Synced` and `Degraded` would mean.

**Hint:** one word compares git with the cluster; the other asks whether the objects work.

**Solution sketch:** `OutOfSync` = live differs from git (here the Deployment's replicas); `Healthy` = the objects that exist work (two pods are Ready). Next: read the diff, decide whether git is right, then sync. `Synced` and `Degraded` = live equals git but the thing does not work (for example a missing image); the repository itself needs a commit.

### Exercise 2 — Poll or webhook

Name one reason to want a webhook in a team, and one reason it cannot work in this lab. What do you use instead, and what does it cost you in time?

**Hint:** think about who can reach whom over the network, and about what 120 seconds plus jitter means for a Friday deploy.

**Solution sketch:** a webhook removes the wait, so a merge is deployed within seconds. GitHub cannot call a laptop behind NAT. Use polling, the Refresh button or `gitops.sh sync`; the cost is up to about three minutes of delay by the documented defaults ([auto-sync page](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)); your measured number from step 6 replaces that.

### Exercise 3 — How fast does the alert fire?

After you set `READY` to `"false"` (step 8), write a timeline: when you ran `sync`, when the pods rolled, when the target went to failing, when the alert went pending, when it fired. Then say what would change if `for: 1m` were `for: 5m`.

**Hint:** the probe runs every 15 seconds; the rule is evaluated on its own interval; the alert needs the condition to hold for the whole `for` period.

**Solution sketch:** pending after the first failed probe is evaluated, firing about `for` later. A longer `for` suppresses short blips and delays a real page by the same amount; a shorter one pages on noise. The clock starts at your `sync`, not at the push, because sync is manual. Write your measured times, not these.

### Exercise 4 — An object that is never read

You apply a `PrometheusRule` through Argo CD. It shows `Synced` and `Healthy` but the Alerts page lacks it. Give two checks in order.

**Hint:** the object exists; ask who is supposed to read it.

**Solution sketch:** (1) the rule is in the cluster (`kubectl get prometheusrule -n opslab`), so the problem is selection, not sync; (2) the Prometheus object's rule selector: this lab sets `ruleSelectorNilUsesHelmValues: false` in `monitoring-values.yaml`, without which the chart only picks rules carrying its own release label. The same applies to the `Probe`.

## Anti-patterns

- **Fixing drift with `kubectl edit` and leaving git alone.** The next sync undoes it, or hides it.
- **Turning on prune before you read what it would delete.** A deleted monitoring object also deletes the alert, silently.
- **Treating `Healthy` as "works for users".** Health here means the objects exist and pods are Ready.
- **One health path for everything.** Alive, ready and user-facing mean different things; separate them on purpose.
- **Putting a secret in the repository** because the lab repository is public. Nothing in it is secret by design; keep it that way.
- **Copying the Argo CD admin password into notes.** Read it when you need it.
- **Installing "latest".** Every version here is pinned; a lab that moves under you cannot be debugged.
- **Running kubectl without a context name on a machine with a company cluster.** Name the context every time.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws amp list-workspaces --profile WORK_PROFILE
aws grafana list-workspaces --profile WORK_PROFILE
aws eks list-clusters --profile WORK_PROFILE
aws cloudwatch describe-alarms --query 'MetricAlarms[].[AlarmName,Namespace,MetricName,StateValue]' --profile WORK_PROFILE
aws ecs list-clusters --profile WORK_PROFILE
```

Questions: does the company run a managed Prometheus or Grafana, and who owns it? Which clusters exist, and which team owns their manifests? Do the alarms you see cover the user-facing path, or only host metrics? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, the timeline of exercise 3, and the blind step.
- **With AI, after your own attempt:** ask for a review of your alert timeline, or ask what a field of an Argo CD Application means and then check the answer on the [Argo CD page](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/) it names. For AWS facts use the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)). Never paste the cluster's admin password or a token into a prompt.

## Done when

- [ ] `gitops.sh cluster`, `argocd` and `monitoring` ended with `OK:` and you recorded the versions you saw.
- [ ] The Application was `Synced` and `Healthy` after a manual sync, and you wrote the status before and after.
- [ ] You changed replicas through git, and wrote the time until `OutOfSync` appeared.
- [ ] Self-heal reverted a live scale, and you wrote what the history showed.
- [ ] `OpslabAppNotReady` fired with the pods still Ready, and you wrote why those two facts agree.
- [ ] The blind step is solved with your own words before `drill reveal`.
- [ ] `./day10/gitops.sh down` ended with `OK:`, and `kind get clusters` does not list `opslab-gitops`.

## Spaced review

15 minutes, from memory, while the downloads run. Model answers are in [`SOLUTION.md`](../labs/day10/SOLUTION.md), "Spaced review, items 1 to 3"; your own Day 2, 3 and 9 notes and [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) are the other sources. Open them only after you wrote yours.

1. **Day 2:** the ALB marks a target unhealthy. What are your first three checks, in order?
2. **Day 3:** what is the difference between a rolling and a blue/green deployment in what the old tasks do, and what proves the new one is safe?
3. **Day 9:** pick one of your three capstone faults. How did you decide which layer to look at first?
4. **Link to today:** the ALB and a Kubernetes Service both use a health endpoint. Which probe removes a pod from a Service, and what does that mean for `/readyz` here? (Answer: [`SOLUTION.md`](../labs/day10/SOLUTION.md), "Spaced review, item 4".)

## Teardown

`./day10/gitops.sh drill restore` if a drill is active, then `./day10/gitops.sh down`: it deletes the cluster `opslab-gitops`, the app image and the folder `labs/out/day10`, and is safe to repeat. Delete your own GitHub repository yourself. Details, what stays on disk and how to check: [`labs/day10/teardown.md`](../labs/day10/teardown.md). Next: [Day 11](day11.md).
