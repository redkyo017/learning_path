# Day 11 solutions

Open this file only after you wrote your own answers. "Observed (author)" means the author ran it on his own machine outside Docker; "expected" means reasoned from the files and the documentation, **unverified**. Your run wins any disagreement.

## Predictions

1. A task is **idempotent** when running it again leaves the system as it was and reports `ok`, not `changed`. Modules such as `file`, `user`, `lineinfile` and `template` describe a state and check it first; `shell` and `command` run whatever you wrote unless you give them a `creates` guard.
2. First run of `site.yml`: group, user, directory, template, line and marker report `changed`, and the template's handler runs (expected `changed=7` in the container; observed on localhost without the account tasks: 5). Second run: `changed=0`.
3. `naive.yml`: both tasks use `shell`, so both report `changed` on every run, and the appended line is added again each time (the file grows). That is non-idempotent twice over.
4. CDK synth turns your code into a CloudFormation template under `cdk.out`; it deploys nothing. It needs credentials only when the code asks AWS something (a lookup). This stack asks nothing, so it needs none.
5. Terraform has one resource per setting; CDK folds the settings into the bucket's properties. Observed (author): CDK 3 resource types, Terraform 6 resources for the same intent.
6. `DetectChanges: false` plus a `triggers` block: the trigger decides which pushes start the pipeline. Per the CodePipeline API reference, specifying a trigger configuration disables default change detection ([API](https://docs.aws.amazon.com/codepipeline/latest/APIReference/API_PipelineTriggerDeclaration.html)); the triggers page gives Detect changes `false` for a push-filter trigger ([page](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-triggers.html), read 2026-11-30), and trigger filters are not supported on V1 ([page](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipeline-types-planning.html)). A push to a branch other than `main` starts nothing; a manual start uses `BranchName`.

## Part A - fixing naive.yml (exercise 1)

One correct shape: use `ansible.builtin.file` with `state: directory` for the folder, and `ansible.builtin.lineinfile` with `line` and `regexp` for the env line, `create: true`. Both then report `ok` on the second run. `changed_when: false` would make the recap lie and is not a fix. Run `./day11/iac.sh naive` twice: `changed=0` the second time is the test.

## Step E - the drift

The helper appended a line `log_level=debug` to `/opt/opslab/opslab.conf` inside the container. The preview (`--check --diff`) shows the template task as changed with a diff that removes that line. The template task notifies the handler `Record reload`; the handler writes a file whose content is the same every time, so it reports `ok`, not `changed`. Expected recap of the repairing run: `changed=1` (the template only). Observed (author, localhost): the repairing run reported `changed=1` and the next run `changed=0`. Use your own recap, not this one.

What you do at work with this: never fix the file by hand and never run the playbook blind in production; preview with `--check --diff` first, read what it says it would change, then run.

## Part B - logical IDs (the rename)

Renaming the construct id `Artifacts` changes the bucket's **logical ID** in the template. CloudFormation sees a resource with a new logical ID and an old one that vanished: it creates a new bucket and, because of the removal policy, deletes (or retains) the old one. For a bucket that holds data that is a replacement, not a rename. The CDK best-practices page says not to change logical IDs of stateful resources ([page](https://docs.aws.amazon.com/cdk/v2/guide/best-practices.md)). Terraform's equivalent trap is renaming a resource block without a `moved` block.

## Exercises beyond the sketches

- **Exercise 2 (preview and handlers):** `--check` runs the modules in a no-change mode and `--diff` shows what a file would become; with `opslab_log_level: debug` the template task is the one that differs. A handler runs only when a task that notifies it reports `changed`; `Record reload` writes a file with the same content every time, so after its first run it reports `ok` even when notified. In a preview a notified handler is expected to be listed too (unverified), so a preview that shows a handler is a preview of a restart.
- **Exercise 3 (CDK vs Terraform):** three differences: resource count (folded settings), generated logical names with hash suffixes versus names you chose, and the synthesized template as an artifact you can diff in a pull request. The thing to review in a CDK PR is the diff of the **synthesized template**, not only the code.
- **Exercise 4 (pipeline):** a push to `feature` matches no trigger include (`main` only), so nothing starts. A manual start uses the action's `BranchName` (main). A connection created by CLI or template starts in `PENDING` and must be completed in the console before the source action can work ([connections](https://docs.aws.amazon.com/dtconsole/latest/userguide/welcome-connections.html)). A Bitbucket **Server** installation is not supported: Bitbucket Cloud only ([page](https://docs.aws.amazon.com/dtconsole/latest/userguide/connections-create-bitbucket.html)).

## Doc conflict, recorded

The CodePipeline user guide's CLI example for triggers shows `"provider": "Connection"`; the API reference and the CloudFormation reference say `providerType` with the value `CodeStarSourceConnection`. `pipeline.json` follows the API reference. Which the service accepts when you call `get-pipeline` on a real pipeline: **check**.

## Spaced review, item 4

Day 10's Application and Day 11's playbook both describe a desired state and report a difference. GitOps reconciles continuously from git; Ansible converges when you run it. The preview in Ansible (`--check --diff`) corresponds to reading the diff in Argo CD before pressing Sync.

## Spaced review, items 1 to 3 (model answers; your Day 1 and Day 10 notes win)

1. **Day 1, a plan shows an unwanted replacement.** Stop before apply. Find which attribute forces the replacement (the plan marks it) and whether the config, the state or a changed provider default caused it; then fix the config or the state so the plan shows no replacement, and re-plan.
2. **Day 1, `import`.** It adds an existing real object to the state under an address in your configuration. It does not create or change the object, and it does not write the configuration for you: the plan after the import must be empty, or the configuration is wrong.
3. **Day 10, `OutOfSync` and `Healthy`.** `OutOfSync`: the live object differs from git. `Healthy`: the objects that exist are working. They answer different questions, so both can be true at once.
4. See "Spaced review, item 4" above.
