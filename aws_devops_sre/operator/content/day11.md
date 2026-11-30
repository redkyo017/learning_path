# Day 11 — Optional: Ansible, CDK, Terraform and a pipeline you only read

Time: 180 minutes (limit 180). Local only: no AWS account, no AWS call, no deploy, nothing that costs money. Start Part A step 1 first (the installs and the image pull are the slow part), do the spaced review while they run.

| Block | Min |
|---|---|
| Spaced review (while the installs run) | 15 |
| Concepts (this file) | 30 |
| Part A: Ansible against a container (setup, play, idempotence, naive draft) | 40 |
| Part B: CDK synth next to Terraform | 30 |
| Part C: annotate a pipeline definition | 20 |
| Exercises 1 to 4 | 15 |
| Blind step (drift in the target container) | 20 |
| Teardown and self-check | 10 |

**Honesty note.** The author ran on his own machine, outside Docker: the CDK synth, the Terraform `fmt`, `init -backend=false` and `validate`, an Ansible run against localhost, and `jq` on the pipeline file. Those are marked "observed (author)". The Docker target, `npm ci` and the helper's own commands were only tested against stub tools: they are "expected, unverified". Your terminal is the evidence; write down each place it differs.

This day is optional and shallow on purpose: it is literacy, not mastery. Your team owns the pipelines you will read; you will probably never write a CodePipeline definition, but you will be asked what one says.

## Why this matters

Three things in a platform engineer's week look like "infrastructure as code" and are not the same: configuring a server (Ansible), describing cloud resources in a general-purpose language (CDK) or in a declarative one (Terraform, which you have used since Day 1), and a pipeline that runs both. Today you do each once, small, and compare. The test is not syntax; it is the question "if I run this again, what changes?"

The most useful habit is the one Ansible forces on you: **idempotence**. A run that changes things every time cannot be reviewed, because the recap tells you nothing. The second most useful is previewing: Ansible's `--check --diff`, Terraform's plan, the CDK's synthesized template. All three give you a diff before anything happens.

Cost: zero. The CDK stack is never deployed or bootstrapped. The only things that grow are disk (node modules, a virtual environment, one image) and nothing in AWS.

## Predict first

Write these in a scratch file before you run anything. Answers: [`SOLUTION.md`](../labs/day11/SOLUTION.md), section "Predictions".

1. What does it mean for an Ansible task to be idempotent, and which modules are, by design, and which are not?
2. First run of the playbook against a clean container: which tasks report `changed`? Second run?
3. A draft playbook uses `shell` to make a folder and to append a line. What does each run do to the file, and what does the recap say?
4. What does `cdk synth` do, and does it need AWS credentials for this stack?
5. The same bucket with the same settings in CDK and in Terraform: which has more resources in its output, and why?
6. A pipeline source action has `DetectChanges: false` and a `triggers` block. What starts the pipeline, and what does a manual start use for the branch?

## Core concepts

### Ansible: desired state, run until nothing changes

- **Inventory, play, task, module.** The inventory lists hosts (here one: the container, over the `community.docker` connection). A play maps hosts to tasks. A task calls a module with arguments. Read `ansible/site.yml` top to bottom before running it.
- **State modules check before they act.** `file` (directory exists with an owner and mode), `user`, `group`, `template` (render a file; replace it only if the content differs), `lineinfile` (this line, exactly once, matched by `regexp`). On the second run they find nothing to do and report `ok`.
- **`shell` and `command` do what you wrote, every time.** `creates:` is a guard that skips the task if a path exists, which is how `site.yml` writes a marker once. Marking a task `changed_when: false` to hide the noise makes the recap lie and is not a fix.
- **Handlers** run once, at the end of the play, only if a task that notifies them changed. `site.yml` notifies a handler when the template changes.
- **Preview.** `--check` runs without making changes where the module supports it, `--diff` shows what a file would become. Read it as you read a Terraform plan: what will change, and is that what I meant?
- **Drift.** Someone edits the file on the host by hand. The next run restores it, and the recap tells you what it had to repair. A playbook that is safe to rerun is the cheap form of "is this host as we say it is".
- **Versions** (read 2026-11-29): ansible-core 2.22.0 from [PyPI](https://pypi.org/project/ansible-core/), which needs Python 3.13 or newer on the controller (your Mac, not the container); the Ansible release page still listed 2.21 as stable the same day, so the two disagree and PyPI was used (upload date: check). community.docker 5.4.1 ([Galaxy](https://galaxy.ansible.com/ui/repo/published/community/docker/)). The target is `python:3.13-slim-bookworm` by tag; its digest: check.

The two tasks of `site.yml` that matter most for idempotence (copied from the file, run on localhost by the author, not in the container):

```yaml
- name: One line is present exactly once
  ansible.builtin.lineinfile:
    path: "{{ opslab_root }}/opslab.env"
    line: "OPSLAB_ENV={{ opslab_environment }}"
    regexp: "^OPSLAB_ENV="
    create: true

- name: Marker is written once, and only if absent
  ansible.builtin.shell: echo provisioned > "{{ opslab_root }}/provisioned"
  args:
    creates: "{{ opslab_root }}/provisioned"
```

The first describes a state; the second is a shell command made safe by a guard. Say which you would rather review.

### CDK and Terraform: same intent, different shape

- **CDK is code that produces CloudFormation.** `cdk synth` runs your program and writes a template into `cdk.out`. Nothing is deployed. Deploying needs a bootstrap and credentials; this lab does neither.
- **Environment-agnostic.** The stack in `cdk/bin/app.js` sets no `env`, so synth needs no account and no Region. Anything that looks something up in AWS (a VPC by tag, an AMI) needs credentials at synth time and makes the template depend on one account's state; the lab forbids that with `--no-lookups` ([synth reference](https://docs.aws.amazon.com/cdk/v2/guide/ref-cli-cmd-synth.html), [Stack API](https://constructs.dev/packages/aws-cdk-lib/v/2.278.0/api/Stack)).
- **Logical IDs.** CDK derives the CloudFormation id of each resource from the construct path plus a hash. Rename a construct and the logical ID changes; CloudFormation treats that as a new resource and a removed one. For a stateful resource that is a replacement. The CDK best-practices page says not to change logical IDs of stateful resources ([page](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md)).
- **Terraform side.** `terraform/main.tf` describes the same bucket with six resources: bucket, versioning, encryption, public-access block, policy, and a log group. CDK folds versioning, encryption and the public-access block into the bucket's properties and adds the policy for you. Different counts are normal.
- **What to review.** In a Terraform pull request you read the plan. In a CDK pull request read the diff of the **synthesized template** as well as the code: the code is a program, the template is what will happen.
- **Versions** (read 2026-11-29): aws-cdk-lib 2.278.0 and the CLI aws-cdk 2.1149.0 need Node 20 or newer ([npm](https://www.npmjs.com/package/aws-cdk-lib)); constructs 10.5.0 is pinned by me (the latest is 10.8.1). Node itself: the 26.x line is LTS, per the [release page](https://nodejs.org/en/about/previous-releases); which of the lines is Active and which Maintenance: check.

### A pipeline you read, not write

`labs/day11/pipeline/pipeline.json` is an invented definition in the shape `aws codepipeline get-pipeline` returns, with placeholder ids. Read it as a set of questions:

- **Who runs it?** `roleArn`: the role the service assumes. **Where do stages hand over?** `artifactStore`: an S3 bucket. **Which version and mode?** `pipelineType` V2 and `executionMode` QUEUED: executions processed one by one in order, which requires V2; the default SUPERSEDED lets a newer execution overtake an older one ([execution modes](https://docs.aws.amazon.com/codepipeline/latest/userguide/concepts-how-it-works.html), [declaration](https://docs.aws.amazon.com/codepipeline/latest/APIReference/API_PipelineDeclaration.html)). Trigger filters are not supported on V1 ([pipeline types](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipeline-types-planning.html), read 2026-11-30). How V1 and V2 are priced: check.
- **Source:** a `CodeStarSourceConnection` action with a `ConnectionArn`, `FullRepositoryId` (workspace/repository), `BranchName` and `OutputArtifactFormat` ([action reference](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-CodestarConnectionSource.html)). The connection service was renamed CodeConnections; older `codestar-connections` ARNs still work; a connection created by CLI or template starts `PENDING` and must be completed in the console; only Bitbucket **Cloud** is supported ([connections](https://docs.aws.amazon.com/dtconsole/latest/userguide/welcome-connections.html), [Bitbucket](https://docs.aws.amazon.com/dtconsole/latest/userguide/connections-create-bitbucket.html)).
- **Triggers:** `DetectChanges` and a `triggers` block with a push filter on `main`. `BranchName` is what a manual start uses ([filters](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-filter.html)). The [triggers page](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-triggers.html) shows Detect changes `false` for a trigger with a push filter, which is why the file says `false`. With a trigger configuration present, default change detection is off ([API](https://docs.aws.amazon.com/codepipeline/latest/APIReference/API_PipelineTriggerDeclaration.html)).
- **Build, approval, deploy:** a CodeBuild action (`ProjectName`), a manual approval (provider `Manual`, `CustomData` shown to the approver, [approvals](https://docs.aws.amazon.com/codepipeline/latest/userguide/approvals-action-add.html)) and an ECS deploy action (`ClusterName`, `ServiceName`, `FileName`, `DeploymentTimeout` in minutes, [ECS action](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-ECS.html)).
The trigger block of the file, the part exercise 4 reads:

```json
"triggers": [
  {
    "providerType": "CodeStarSourceConnection",
    "gitConfiguration": {
      "sourceActionName": "Bitbucket",
      "push": [{ "branches": { "includes": ["main"] } }]
    }
  }
]
```

Note that `sourceActionName` must match the name of the source action (`Bitbucket`); a mismatch is one of the first things to check when a pipeline never starts (expected, unverified: no pipeline was created).

- **Doc conflict.** The user-guide trigger example writes `"provider": "Connection"`; the API reference writes `providerType` with the value `CodeStarSourceConnection`. The file follows the API reference. What a real `get-pipeline` returns: check.

## AWS guidance

### Recommendations

1. **Keep a CDK stack environment-agnostic unless it must look something up, and do not let synth call the network.** A template that depends on one account's live state cannot be reviewed anywhere else ([best practices](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md), [synth](https://docs.aws.amazon.com/cdk/v2/guide/ref-cli-cmd-synth.html)).
2. **Never change the logical ID of a stateful resource**: it replaces the resource. Move it deliberately, with a plan, not by renaming ([best practices](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md)).
3. **Use CodeConnections for third-party sources and finish the handshake**: a connection made by CLI or template is `PENDING` until someone completes it, and Bitbucket Server is not supported ([connections](https://docs.aws.amazon.com/dtconsole/latest/userguide/welcome-connections.html)).
4. **Put filters in the trigger, and say which branch a manual start uses**: with a trigger configuration the `BranchName` is only the manual default ([filters](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-filter.html)).
5. **Check where your repositories live before assuming a service.** AWS CodeCommit closed to new customers on 2024-07-25 and became available to new customers again on 2025-11-25 ([history](https://docs.aws.amazon.com/codecommit/latest/userguide/history.html), [blog](https://aws.amazon.com/blogs/devops/aws-codecommit-returns-to-general-availability/)). Your team hosts on Bitbucket; the pipeline reaches it through a connection.

### Use cases

- **A team's pipeline stops starting after a repository move**: read the `ConnectionArn` and the connection's status first, then the trigger filter ([connections](https://docs.aws.amazon.com/dtconsole/latest/userguide/welcome-connections.html), [filters](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-filter.html)).
- **A CDK change looks small in the code and large in the template**: read the synthesized diff before approving, and look for replaced resources ([best practices](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md)).
- **A deploy stage waits on an ECS service**: the action's `DeploymentTimeout` is the wait in minutes ([ECS action](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-ECS.html)); the deploy-side evidence is Day 2 and Day 3.

### Practice

- [CodeStarSourceConnection action reference](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-CodestarConnectionSource.html): every source key in the lab file, in one page.
- [Trigger filters](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-filter.html): the `triggers` block and the manual-start rule, as in exercise 4.
- [CDK best practices](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md): the logical-ID rule behind Part B.
- No AWS workshop for this day was looked up (check).

## Evidence map

| Hop or question | Evidence | Command |
|---|---|---|
| Is the target up and what is on it? | file list and config | `./day11/iac.sh target show` |
| What would a run change? | per-task changed or ok, diff | `./day11/iac.sh play --check --diff` |
| Is the playbook idempotent? | second recap says `changed=0` | `./day11/iac.sh idem` |
| What does the CDK stack become? | resource types in the template | `./day11/iac.sh cdk-synth` |
| How does it differ from Terraform? | two lists of resource types | `./day11/iac.sh compare` |
| Does the pipeline file parse and hold only placeholders? | stages, actions, providers | `./day11/iac.sh pipeline-check` |
| Did my notes cover every key? | list of missing keys | `./day11/iac.sh notes-check out/day11/notes.md` |

## Lab

Full text, expected output and fixes: [`labs/day11/README.md`](../labs/day11/README.md). Answers: [`labs/day11/SOLUTION.md`](../labs/day11/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`. Neither helper calls `aws` or `terraform`; the Terraform validate step is typed by you in a copy under `labs/out/day11`.

### Part A - Ansible (40 min, start first)

```sh
cd aws_devops_sre/operator/labs
brew install python@3.13 node jq
./day11/iac.sh check
./day11/iac.sh ansible-setup
./day11/iac.sh target up
./day11/iac.sh play
./day11/iac.sh idem
```

Before `play`, write per task whether you expect `changed` or `ok`, first run and second. Then the draft that is not idempotent:

```sh
./day11/iac.sh naive
./day11/iac.sh naive
./day11/iac.sh target show
```

`target show` lists both folders: `/opt/opslab` and `/opt/opslab-naive`, where the draft writes. Look at the second file after each run.

### Part B - CDK and Terraform (30 min)

```sh
./day11/iac.sh cdk-synth
./day11/iac.sh compare
mkdir -p out/day11/tf
cp day11/terraform/main.tf out/day11/tf/main.tf
( cd out/day11/tf && terraform fmt -check && terraform init -backend=false && terraform validate )
```

Write the three differences you see. Then rename the construct id `Artifacts` in `day11/cdk/lib/stack.js`, synth again, read the new key, and change it back.

### Part C - the pipeline (20 min)

```sh
./day11/iac.sh pipeline-check
```

Write one line per key in `labs/out/day11/notes.md`, run `notes-check`, then compare with the example notes in the lab folder.

### Step E - blind step (20 min)

```sh
./day11/iac.sh target drift
```

The helper edited the target by hand and does not say how. Find it with the preview, name the task and the line, and say what the repairing run and the one after will report. Answers: [`SOLUTION.md`](../labs/day11/SOLUTION.md), "Step E".

## Exercises

### Exercise 1 — Make the draft idempotent

Rewrite `ansible/naive.yml` so that two runs in a row leave the second recap at `changed=0` without `changed_when: false`. Test with `./day11/iac.sh naive` twice.

**Hint:** replace each `shell` with a module that describes the state: a directory, a line present exactly once.

**Solution sketch:** `ansible.builtin.file` with `path` and `state: directory` for the folder; `ansible.builtin.lineinfile` with `path`, `line`, `regexp` and `create: true` for the env line. Both report `ok` on the second run, and the file keeps one copy of the line.

### Exercise 2 — Preview and handlers

With the target in the state of Part A, change `opslab_log_level` from `info` to `debug` in the `vars` of `ansible/site.yml` and run `./day11/iac.sh play --check --diff`; then put the value back. Say what the preview lists, what it did not change, and when a handler runs.

**Hint:** a preview changes nothing; a handler needs a task that reports `changed` and notifies it.

**Solution sketch:** the preview lists the template task with a diff (`info` becomes `debug`), and the file on the target is unchanged until a real run. A handler runs at the end of a play only if a task that notifies it reported `changed`; more in `SOLUTION.md`.

### Exercise 3 — Three differences

From `compare` and the two files, name three differences between the CDK stack and the Terraform file, and one thing you would review in a CDK pull request that you would not in a Terraform one.

**Hint:** count resources, look at the names, and ask what the reviewer is shown.

**Solution sketch:** resource count (three folded settings), generated hashed logical names versus names you chose, and a template that is produced by a program. Review the diff of the synthesized template, not only the source.

### Exercise 4 — What starts it?

Using only `pipeline.json` and the [filters page](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-filter.html): a developer pushes to `feature/x`; later someone presses Release change. What starts, which branch does each use, and what must be true of the connection?

**Hint:** read the `triggers` block first, then `BranchName`, then the connection's status.

**Solution sketch:** the push matches no include (`main` only), so nothing starts. A manual start uses `BranchName` (`main`). The connection must be `AVAILABLE`; one created by CLI or template starts `PENDING` until the handshake is completed in the console.

## Anti-patterns

- **Hiding a noisy task with `changed_when: false`.** The recap then proves nothing.
- **Using `shell` for something a state module does.** It is not idempotent and not previewable.
- **Running a playbook against production without `--check --diff` first.**
- **Letting CDK synth call AWS.** The template then depends on one account's state and cannot be reviewed elsewhere.
- **Renaming a construct holding data.** The logical ID changes and CloudFormation replaces it.
- **Reading only the CDK code in review.** The synthesized template is what happens.
- **Editing another team's pipeline to "see what happens".** Read it, write notes, ask the owner.
- **Assuming a source service from habit.** Check where the repository is and how the connection was made.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws codepipeline list-pipelines --profile WORK_PROFILE
aws codepipeline get-pipeline --name PIPELINE_NAME --profile WORK_PROFILE
aws codeconnections list-connections --profile WORK_PROFILE
aws cloudformation describe-stacks --query 'Stacks[].[StackName,StackStatus]' --profile WORK_PROFILE
```

Questions: which connections are `AVAILABLE` and which are `PENDING`? Which trigger filters do your team's pipelines use? Does the pipeline have a manual approval, and who may approve it? Which stacks were made by CDK (look at the stack's tags and template, read-only)? Do not add the company account to `lab.env`, and do not edit a pipeline.

## With / without AI

- **Without AI:** the predictions, the pipeline notes, and the blind step.
- **With AI, after your own attempt:** paste your notes (placeholders only, never real ARNs or account ids) and ask what you missed, or ask for a review of your fixed `naive.yml`. Check any AWS field it names against the AWS page it cites, using the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)).

## Done when

- [ ] `idem` ended with `OK:` and you wrote the recap of both runs before reading the answers.
- [ ] Your fixed `naive.yml` gives `changed=0` on the second run without `changed_when: false`.
- [ ] You synthesized the CDK stack, listed three differences from the Terraform file, and wrote what the rename does.
- [ ] You have one line per key for the pipeline and `notes-check` listed nothing missing.
- [ ] The blind step is solved in your words before you opened `SOLUTION.md`.
- [ ] `./day11/iac.sh down` ended with `OK:` and `docker ps -a` does not list `opslab-ansible-target`.

## Spaced review

15 minutes, from memory, while the installs run. Model answers are in [`SOLUTION.md`](../labs/day11/SOLUTION.md), "Spaced review, items 1 to 3"; your own Day 1 and Day 10 notes and [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) are the other sources. Open them only after you wrote yours.

1. **Day 1:** you run a plan that shows a replacement of a resource you did not mean to touch. What are your first two steps?
2. **Day 1:** what does an `import` change, and what does it not change?
3. **Day 10:** an Argo CD Application is `OutOfSync` and `Healthy`. What does each word say?
4. **Link to today:** both Argo CD and an Ansible run can repair drift. Which does it continuously, and which when you run it? (Answer: [`SOLUTION.md`](../labs/day11/SOLUTION.md), "Spaced review, item 4".)

## Teardown

`./day11/iac.sh down` removes the container `opslab-ansible-target` and `labs/out/day11` (virtual environment, CDK copy, Terraform copy, your notes: copy them out first). Add `--image` only if no other project uses the Python image. Details and checks: [`labs/day11/teardown.md`](../labs/day11/teardown.md). Nothing was created in AWS, so there is nothing to remove there. Back to the [track overview](../README.md).
