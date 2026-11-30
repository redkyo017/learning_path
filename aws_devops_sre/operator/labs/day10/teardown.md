# Day 10 teardown

Nothing in this lab touches AWS, so nothing here costs money. What it leaves behind is disk and memory on your Mac.

```sh
cd aws_devops_sre/operator/labs
./day10/gitops.sh drill restore
./day10/gitops.sh down
```

- `drill restore` is only needed if you started the blind step and did not finish it; with no drill recorded it prints a refusal, which is fine.
- `down` deletes the kind cluster `opslab-gitops`, the image `opslab-app:day10` and the folder `labs/out/day10`. It is safe to run twice, and safe when the cluster is already gone. It needs Docker running and refuses without it.
- `kind delete cluster` removes the context `kind-opslab-gitops` from your kubeconfig and may leave `kubectl` with no current context (expected, unverified). If you use a company or Docker Desktop context, check with `kubectl config current-context` and switch back yourself.
- Stop every `forward` tab with Ctrl-C first, or the port stays busy.
- It does **not** delete your GitHub repository: delete that yourself in the repository settings once you no longer need it. It is public, so do not leave it holding anything you would not publish.
- It does not remove the downloaded images (`kindest/node`, the Go build image). To see what Docker still holds, run `docker images`; remove an image you recognise with `docker rmi NAME:TAG`. Do not run a blanket prune: it can remove things from other courses.
- The Homebrew tools (`kind`, `helm`) stay installed. Day 11 does not need them.

Check that nothing is left: `kind get clusters` must not list `opslab-gitops`, and `docker ps` must show no `opslab-gitops-control-plane` container.
