# Prompt for Phase 3

How to use: open a terminal, start Claude Code in the repo, paste the block below. Change the two bracketed choices first if you want.
Everything from Phases 1-2 is on disk. A shutdown does not lose it; if you have not committed it yet, do not run `git clean`, `git stash -u` or `git checkout .`.
Start Docker Desktop first if you keep "yes" for Docker.

```text
Continue the msk_operator path: build Phase 3 (Days 7-10, the last phase).

Work in kafka_practice/msk_operator. Read in this order before doing anything: skill_roadmap_mcp.md and LESSONS.md (repo root),
LEARNER_PROFILE.md, then in kafka_practice/msk_operator: RECAP.md, docs/superpowers/BUILD_STATE.md, the spec in
docs/superpowers/specs/, docs/superpowers/CONSTRAINTS.md, docs/superpowers/research/FACTS.md, docs/superpowers/ENHANCEMENTS.md.
Do not redo Phases 1-2. First check that the msk_operator files are there and note in git log/status whether Phases 1-2 are committed.

Build: Day 7 rolling upgrade 3.9.2 to 4.2.2 under load (local) and client audit; Day 8 ZooKeeper to KRaft readiness audit script (Z1-Z8),
go/no-go, runbook, game day; Day 9 cluster operations, storage, Express choice, DR, SCRAM/ACL lite; Day 10 no-notes checkpoint 2,
capstone with blind faults and handover pack. Then the final review, LESSONS.md entry, RECAP.md, README, BUILD_STATE and memory updates.

Time: stop at [2 hours]; if it will not fit, stop at a day boundary and record where to resume. Budget: 6 of 12 agents used; stop and ask
before going past 18 agents or 1.5M output tokens. Sonnet subagents write the files; you review and run.
Docker: [yes] - you may pull apache/kafka:3.9.2 and 4.2.2, run this path's local labs and the Phase 3 labs, and remove only the
msk-operator containers and volumes. Run new labs before you call them done; leave other projects' containers alone.
Terraform: only init, validate and test with a mock provider, in a scratch copy, without credentials.
Tools: docs/superpowers/tools/chk.py (checker: python3 -I, from the msk_operator folder) and tools/runlab.py (runs a lab's blocks).

Rules: facts only from official docs or the MCP, with link and date; unresolved = "check". No AWS calls to any account. No secrets,
account ids or company names in files. No commits on master, never push; leave the Phase 3 changes uncommitted on master.
The open question that matters most is Z9 (does a Connect 2.7.1 connector survive the KRaft migration): look for an official answer once,
and if there is none keep it as an open check, do not guess.
At the end say plainly what was built, run, not run, changed or skipped, and what I do first.
```

Short form, if you prefer the defaults: "Run the prompt in kafka_practice/msk_operator/NEXT_PHASE_PROMPT.md."
