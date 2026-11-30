# Day 11 teardown

Nothing in this lab touches AWS, so nothing here costs money. It leaves a container, a virtual environment, node modules and some images on your Mac.

```sh
cd aws_devops_sre/operator/labs
./day11/iac.sh down
```

- `down` removes the container `opslab-ansible-target` and the folder `labs/out/day11` (the virtual environment, the collections, the CDK copy with its node modules, the Terraform copy, your notes). Copy your notes out first if you want them. It is safe to run twice and needs Docker running.
- `./day11/iac.sh down --image` also removes the image `python:3.13-slim-bookworm`. Only use it if no other project of yours uses that image: it removes a shared image by name.
- The downloaded Terraform provider lives inside `labs/out/day11/tf`, so `down` removes it too.
- Homebrew packages (`python@3.13`, `node`, `jq`) stay installed.
- Nothing was bootstrapped or deployed, so there is nothing in any AWS account to remove.

Check: `docker ps -a` must not list `opslab-ansible-target`, and `ls out` must not list `day11`.
