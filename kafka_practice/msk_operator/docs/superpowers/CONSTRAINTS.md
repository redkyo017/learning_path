# CONSTRAINTS for writers

- Plain English, short sentences, reader: senior Go engineer, new to Kafka. No filler, no invented numbers.
- Facts: only ids in `research/FACTS.md`, cited like (Z4) with the source link on first use in a file. Status K or I must be
  said aloud: "not confirmed". Kafka basics that do not change (what a partition is) need no id.
- Day file sections, in order: `# Day N - title`, `## Why this matters`, `## Recall gate` (5 min, omit on Day 0),
  `## Core concepts`, `## Lab`, `## Exercises` (each with **Hint:** and **Solution sketch:**), `## Common mistakes`
  (mistake -> how you notice -> instead), `## Done when`, `## Spaced review` (omit on Days 0-1), `## Teardown`,
  `## Depth if you want it` (links into `../../content/dayNN.md`).
- Budget 150-260 lines per day file; 3 h plan shown as a time table under the title.
- Each lab folder: `README.md` (steps, expected output shape, "Status: not run by anyone as of 2026-11-30"), `SOLUTION.md`.
- Every day ends with one page the learner adds to `ops-notebook/` (their own folder, not shipped filled in).
- Commands: pasteable, zsh and bash safe, no comments inside pasteable blocks. Run Kafka tools through
  `labs/local/k.sh <tool> <args>`; compose through `labs/local/lab.sh up|up-connect|down|wipe|ps|logs S|stop S|kill S...|start S`.
  Service names: kafka1 kafka2 kafka3 connect1 connect2. Host REST: http://localhost:18083 and http://localhost:18084.
  Inside the network brokers are kafka1:9092. Topics used: `orders` (RF 3), `fragile` (RF 1).
- Predicted output is written as "you should see something like", never as a captured run.
- Never: secrets, account ids, company names, git commands, aws mutating calls outside a guarded script.
- Phase 2: an AWS script takes `--profile` and `--region` explicitly, calls only list/describe/get verbs, prints the account it is on
  masked to the last 4 digits, never prints connectorConfiguration values, and must also run offline from fixtures.
- Terraform: no provider download allowed during authoring; run `terraform fmt -check` only and label "not validated".
