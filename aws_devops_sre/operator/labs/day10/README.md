# Day 10 lab: GitOps and metrics on a local kind cluster

Local only: no AWS account, no AWS call. Run everything from `aws_devops_sre/operator/labs`. Docker Desktop must be running.

**Status of every output below.** Nothing in this lab was run on Docker, kind, Helm, Argo CD, Prometheus or Grafana when it was written. Every line under "Expected" is **expected, unverified**: if your screen differs, your screen wins, and the difference is something to write down. The helper `gitops.sh` was only tested against stub tools.

## Versions (read 2026-11-29)

| Piece | Version | Where it is pinned |
|---|---|---|
| kind node image | `kindest/node:v1.37.0` with its digest | `day10/kind-config.yaml` |
| Argo CD | v3.6.3 | `ARGO_VERSION` in `day10/gitops.sh` |
| kube-prometheus-stack chart | 94.2.2 (Prometheus v3.16.0, operator v0.95.2) | `KPS_VERSION` |
| prometheus-blackbox-exporter chart | 12.0.0 (exporter v0.29.1) | `BBOX_VERSION` |
| Grafana | whatever the chart ships (check on the Grafana page after install) | chart |

Compatibility of Argo CD v3.6.3 and chart 94.2.2 with Kubernetes 1.37: **check** (neither project's page was confirmed). If an install fails with an API error, record it and use the node image your installed kind version defaults to, instead of guessing.

## Prerequisites

```sh
brew install kind helm
./day10/gitops.sh check
```

Expected (unverified): a line starting `OK:`. A missing tool prints `not found` with the brew name; Docker not running prints `Docker is not running`.

**Your kubectl context.** `kind create cluster` adds the context `kind-opslab-gitops` to your kubeconfig and makes it the current one, and deleting the cluster removes it again (expected, unverified). If you also have a company or Docker Desktop context, run `kubectl config current-context` before and after, and switch back yourself. Every command in this lab names its context, so it works whichever is current. You also need a GitHub account with a way to push over HTTPS or SSH (your own setup), and a browser.

Memory: the cluster runs Argo CD, Prometheus, Grafana and two app pods in one Docker VM. Give Docker Desktop at least 4 GB; the real need is **check**.

## Step 1 - cluster and image (about 10 minutes, mostly downloads)

```sh
./day10/gitops.sh cluster
```

It builds `opslab-app:day10` from `aws_devops_sre/operator/app` (the first build pulls the Go image), creates the cluster `opslab-gitops` (kubectl context `kind-opslab-gitops`) and loads the image into it. A cluster that already exists is not recreated. Every command in this lab names that context; the helper refuses a cluster name that does not start with `opslab-`, so it cannot touch another context.

Expected (unverified): `OK: cluster opslab-gitops ready, image opslab-app:day10 loaded`.

If this step is interrupted (Ctrl-C, Docker restart), do not rerun it on a half-made cluster: run `./day10/gitops.sh down` first, then start again. A rerun on a finished cluster is safe.

## Step 2 - Argo CD (about 5 minutes)

```sh
./day10/gitops.sh argocd
./day10/gitops.sh password
```

Argo CD is installed from the pinned release manifest with server-side apply. The password is read from the cluster at that moment; it is not stored anywhere, so do not paste it into notes. The Application's `sync` command in step 4 is built with the namespace option inside the operation itself, because Argo CD does not copy `syncOptions` from the Application into an operation made with kubectl ([page](https://argo-cd.readthedocs.io/en/stable/user-guide/sync-kubectl/), re-read 2026-11-30). In a second terminal tab, leave this running while you use the UI:

```sh
./day10/gitops.sh forward argocd
```

Open `https://localhost:8080`, accept the self-signed certificate, log in as `admin`.

## Step 3 - Prometheus, Grafana, blackbox exporter (about 10 minutes)

```sh
./day10/gitops.sh monitoring
```

Alertmanager and the default rule set are off on purpose (`monitoring-values.yaml`): the alert is read on the Prometheus Alerts page. Open Prometheus and Grafana later with:

```sh
./day10/gitops.sh forward prometheus
./day10/gitops.sh forward grafana
```

One forward per terminal tab. Prometheus is at `http://localhost:9090`, Grafana at `http://localhost:3000` (the chart's `adminPassword` line is commented out in `values.yaml`, so Grafana makes its own password; read the login with `./day10/gitops.sh password grafana`: expected, unverified, it reads the secret `kps-grafana`, keys `admin-user` and `admin-password`).

## Step 4 - your own public repository, then the Application (about 15 minutes)

```sh
./day10/gitops.sh repo
```

This copies `day10/gitops/opslab` into `labs/out/day10/gitops-repo` (that folder is **your clone** from now on) and makes **one local commit** with the name `opslab`, set in that repository's own config, so your global git name, email and signing setup are not used and not published. It never pushes. Rerunning it with no change says so; rerunning it after you edited the clone refuses, because it would overwrite your work (delete the folder yourself to start over). Create an **empty public** repository on your own GitHub account (no README), then run the two git commands that `repo` printed (a remote add, then a push). The repository must hold no secret: it is public by design, so the cluster needs no credentials.

```sh
./day10/gitops.sh app https://github.com/YOU/opslab-gitops
./day10/gitops.sh status
```

Replace `YOU` with your account. The Application starts with **manual** sync. Expected (unverified): `OutOfSync` and `Missing` in the status columns, and no namespace `opslab` yet. Open the Application in the UI, read the diff, then:

```sh
./day10/gitops.sh sync
./day10/gitops.sh status
```

Expected (unverified): within about a minute `Synced` and `Healthy`, two pods of `opslab-app`, a `PrometheusRule` named `opslab-app`.

## Step 5 - read the evidence (about 5 minutes)

In Prometheus (`forward prometheus`): Status, Targets (a probe job named `opslab-app`), then Alerts (`OpslabAppNotReady`, `OpslabAppReplicasLow`; both should be inactive). In Grafana: a dashboard titled `opslab-app` shows the probe result and the probe duration. The dashboard assumes the data source uid `prometheus`, which the pinned chart's `values.yaml` sets (read 2026-11-30); whether the panels find it on a live cluster is **unverified**: if a panel says "data source not found", open the data source list, copy the real uid, and write it in your notes. That is a lab finding, not a mistake of yours.

## Step 6 - change through git, not through kubectl (about 10 minutes)

In your clone (`labs/out/day10/gitops-repo`), open `opslab/deployment.yaml` in your editor and change `replicas: 2` to `replicas: 3`. Then:

```sh
git add opslab/deployment.yaml
git commit -m "three replicas"
git push
```

Do not sync yet. Watch `./day10/gitops.sh status`: Argo CD finds the change by polling (the docs say about 120 seconds plus up to 60 seconds of jitter; the exact wait is yours to measure), or you can press Refresh in the UI. Record how long it took to show `OutOfSync`. Then `./day10/gitops.sh sync` and watch the third pod appear.

## Step 7 - automated sync and self-heal (about 10 minutes)

```sh
kubectl --context kind-opslab-gitops -n argocd patch application opslab-app --type merge -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
kubectl --context kind-opslab-gitops -n opslab scale deployment/opslab-app --replicas=1
./day10/gitops.sh status
```

Expected (unverified): within seconds the Deployment returns to three replicas, because self-heal reverts a live change that is not in git (the docs give 5 seconds as the self-heal wait). Write down what you saw, and what the Application's history in the UI recorded.

Then turn automated sync off again, so the blind step can show drift:

```sh
kubectl --context kind-opslab-gitops -n argocd patch application opslab-app --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
```

## Step 8 - make the alert fire (about 15 minutes)

Work in your clone. Automated sync has been off since the end of step 7, so nothing is applied until you sync.

1. In `opslab/deployment.yaml`, change the value of the `READY` environment variable from `"true"` to `"false"`. Commit and push.
2. Run `./day10/gitops.sh status` until it shows `OutOfSync` (or press Refresh in the UI). Argo CD may not have seen the commit yet; it finds it by polling, as in step 6.
3. Run `./day10/gitops.sh sync`. Write down the time: it is the start of your timeline for exercise 3.
4. Open the Prometheus Alerts page and watch `OpslabAppNotReady` go pending, then firing.
5. While it fires, `./day10/gitops.sh status` still shows pods `Ready`. Write down why those two facts do not contradict each other (answer: `SOLUTION.md`, "Step 8").
6. Put the value back to `"true"`. Commit and push. Run `status` until it shows `OutOfSync` again, then run `./day10/gitops.sh sync` and watch the alert resolve.
7. Finish with `./day10/gitops.sh status`: it must show `Synced` and `Healthy` before you start step 9.

## Step 9 - blind step (25 minutes)

Start only after steps 1 to 8 are green, you wrote your notes, and automated sync is off (end of step 7). `drill inject` refuses while self-heal is on, or while the Application is not `Synced` and `Healthy`, because Argo CD would otherwise undo the change within seconds or the starting point would be unclear.

```sh
./day10/gitops.sh drill inject
```

Something was changed directly in the cluster, not in git. You do not get told what. Find it with Argo CD, `kubectl` and the dashboard, say what it is, write the one-line fix **in git terms** (what would you check in the repository, and what would you do to the live state), then:

```sh
./day10/gitops.sh drill reveal
./day10/gitops.sh drill restore
./day10/gitops.sh status
```

`restore` asks Argo CD for a forced sync, so the live state returns to what git says. Safe to run when nothing is wrong; with no drill recorded it refuses and says so. Injecting twice without restoring is refused.

## Step 10 - teardown

[`teardown.md`](teardown.md). Answers: [`SOLUTION.md`](SOLUTION.md).
