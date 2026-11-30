# Day 11 lab: Ansible, CDK and a pipeline definition

Local only: no AWS account, no AWS call, no deploy. Run everything from `aws_devops_sre/operator/labs`. Docker Desktop must be running for Part A.

**What was observed and what was not.** The author ran on his own machine, outside Docker: the CDK synth (after `npm install`, with no credentials set), `terraform fmt -check`, `init -backend=false` and `validate` on `terraform/main.tf`, `ansible-playbook` against **localhost** (not the container) with `--skip-tags account`, `--syntax-check` on `naive.yml`, and `jq` on `pipeline.json`. Marked "observed (author)" below. Everything that involves the Docker target, `npm ci` and the helper's own commands is **expected, unverified**; the helper was only tested against stub tools. Your terminal wins any disagreement.

## Versions (read 2026-11-29)

| Piece | Version | Pinned in |
|---|---|---|
| ansible-core | 2.22.0 (needs Python 3.13 or newer on the Mac) | `ansible/requirements.txt` |
| community.docker collection | 5.4.1 | `ansible/requirements.yml` |
| aws-cdk-lib / aws-cdk CLI | 2.278.0 / 2.1149.0 (Node 20 or newer) | `cdk/package.json`, `cdk/package-lock.json` |
| constructs | 10.5.0 (the latest is newer: this one is pinned on purpose) | `cdk/package.json` |
| Terraform provider | `~> 6.0`, Terraform `>= 1.9` | `terraform/main.tf` |
| Target image | `python:3.13-slim-bookworm` by tag only; digest: check | `TIMAGE` in `iac.sh` |

ansible-core 2.22.0 comes from PyPI. The Ansible release page, read the same day, still listed 2.21 as the stable release: the two disagree and PyPI was used (upload date: check).

## Prerequisites

```sh
brew install python@3.13 node jq
./day11/iac.sh check
```

Expected (unverified): a line starting `OK:`. Terraform is optional (only for the validate step in Part B). If Python is installed under another name, run `PYTHON=/path/to/python3.13 ./day11/iac.sh check`.

## Part A - Ansible and idempotence (40 minutes)

```sh
./day11/iac.sh ansible-setup
./day11/iac.sh target up
./day11/iac.sh play
./day11/iac.sh target show
```

`ansible-setup` makes a virtual environment under `labs/out/day11` and installs the pinned versions (it needs the network). `target up` starts the container `opslab-ansible-target` from `python:3.13-slim-bookworm` (pulled once). `play` runs `ansible/site.yml` over the `community.docker` connection: the host in `ansible/inventory.ini` **is** the container name.

Before you run `play`, read `site.yml` and write down, per task, whether you expect `changed` or `ok` on a first run and on a second. Expected (unverified): the first run reports `changed=7` (group, user, directory, template, line, marker, handler), the second `changed=0`. On localhost with `--skip-tags account` the author observed `changed=5` then `changed=0` (no group, no user task).

```sh
./day11/iac.sh idem
```

`idem` runs the playbook twice and exits 0 only if the second run reports `changed=0`.

### The draft that is not idempotent

```sh
./day11/iac.sh naive
./day11/iac.sh naive
./day11/iac.sh target show
```

Read the recap after each run. Then fix `ansible/naive.yml` (exercise 1) so a second run changes nothing. Your fix must not hide the change with `changed_when: false`.


## Part B - CDK synth and Terraform, side by side (30 minutes)

```sh
./day11/iac.sh cdk-synth
./day11/iac.sh compare
```

`cdk-synth` copies `cdk/` to `labs/out/day11/cdk`, runs `npm ci` there (network once), and runs `cdk synth --no-lookups` with the AWS variables removed and the config files pointed at `/dev/null`, so it cannot find or use credentials. The stack is **environment-agnostic** (no account, no Region), so synth needs neither. Nothing is deployed and the lab never runs `cdk deploy` or `cdk bootstrap`.

Observed (author), with `npm install` instead of `npm ci`: the template holds an S3 bucket, a bucket policy and a log group with 1-day retention. Terraform's file holds six resources for the same intent (bucket, versioning, encryption, public access block, bucket policy, log group): CDK folds three of them (versioning, encryption, public access block) into the bucket's properties.

Now the Terraform side, in a copy so nothing lands in the lab folder:

```sh
mkdir -p out/day11/tf
cp day11/terraform/main.tf out/day11/tf/main.tf
( cd out/day11/tf && terraform fmt -check && terraform init -backend=false && terraform validate )
```

Observed (author): `fmt -check` clean, `validate` says valid. `init -backend=false` downloads the AWS provider and needs the network; it does not need credentials, and there is no `plan` or `apply` here, ever.

### Logical IDs

Edit the construct id `Artifacts` in `cdk/lib/stack.js` to `Artifacts2`, run `./day11/iac.sh cdk-synth` again, compare the bucket's key in the listing, then change it back. Write what a deploy of the renamed version would do to a bucket that holds data (answer: `SOLUTION.md`).

## Part C - read a pipeline definition (20 minutes)

```sh
./day11/iac.sh pipeline-check
```

It parses `pipeline/pipeline.json` and prints stage, action, category and provider. Write your own notes first, one line per key, in a file under `labs/out/day11` (for example `notes.md`); copy it elsewhere before teardown if you want to keep it. Then:

```sh
./day11/iac.sh notes-check out/day11/notes.md
```

It lists the keys your notes never mention (it checks for the words, not for their meaning). Only after that open `pipeline/pipeline-notes.example.md` and compare. The definition is a made-up example with placeholder ids; nothing in it points at a real pipeline.

## Step E - blind step: drift (20 minutes)

Finish Part A first. Then, with the target up and `idem` green:

```sh
./day11/iac.sh target drift
```

The helper changed the target by hand and does not say how. Before you run anything else, write down which task will report `changed`, whether a handler will run, and what a preview shows. Then find the change with the preview and confirm it with `target show`:

```sh
./day11/iac.sh play --check --diff
./day11/iac.sh target show
./day11/iac.sh play
./day11/iac.sh idem
```

Expected (unverified): the preview shows a diff and changes nothing; the real run repairs the file; `idem` ends with `OK:`. Answers: `SOLUTION.md`, "Step E".

## Teardown

[`teardown.md`](teardown.md). Answers: [`SOLUTION.md`](SOLUTION.md).
