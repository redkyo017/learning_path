---
name: building-roadmap-path-from-official-mcp
description: Use when asked to build a learning path from a roadmap.sh roadmap (PDF or page) whose facts come from an official knowledge MCP server (AWS Knowledge, Google Developer Knowledge, Confluent, ...) - or any path with many fast-changing vendor facts where cost and speed matter.
---

# Building a Path from a Roadmap + an Official Knowledge MCP

Sub-skill of `skill.md`. Everything there still holds (Step 0, scratch branch and teardown, standing constraints,
hints + solution sketches, labs repo split). Where the two differ, **this file wins**. Prompts: `prompt_roadmap_mcp.md`.

**Announce at start:** "I'm using the building-roadmap-path-from-official-mcp skill."

**Overrides.** Still use `superpowers:subagent-driven-development` for its ledger, briefs and review packages, but these
standing instructions of the learner replace its 5-round fix loop and review-every-task rule with Steps 6 and 8 below, and
`superpowers:writing-plans`' per-task test steps with Step 7. Small paths (lite): write in the main session, no agents.

**Read `LESSONS.md` before anything else.** It holds what the last runs cost and what to do differently.

## Core principle

**Reviews guess; a live run knows.** Spend on three things: facts checked once, one careful review, and an early live
run by the learner. Do not spend on endless fix rounds or on test suites for course tooling.

## Step 1 - Size gate (before the spec)

Show this table filled in, with a recommendation, and wait for a choice. The size also sets the number of days: the
learner's day count is the default, and any extra day needs an OK.

| | Lite | Standard (default) | Deep |
|---|---|---|---|
| Deliverable | notes + exercises, small labs | one growing stack, labs, checkpoint, capstone | adds fault drills, optional days |
| Writers in parallel | 1 | 2 | 3 |
| Review | final review only | 1 per batch + final | 1 per batch + final |
| Fix rounds per batch | 1 | 1 | 2 |
| Agents, whole path | up to 5 | up to 15 | up to 30 |

The numbers are budgets set by judgment, not measurements: correct them in `LESSONS.md` after each run. Give a token
and time estimate based on past runs listed there; if there is no comparable run, say so.

**Stop rule.** Log agents and fix rounds used in the plan's ledger. At 1.5x the agreed agents, time or tokens: stop, report,
and offer "cut scope / ship as is / continue". A stop is for the learner to decide, not something to ignore.

## Step 2 - Roadmap triage (cheap, main session, no agents)

1. Get the topic list from the source given (PDF first; say what could not be read). Never invent topics.
2. Map each topic: **core / lite / already in this repo (link) / skipped (reason)**. Search existing paths first.
3. Rank core topics by the learner's *job outcome*, not the roadmap's order. Write only those days.
4. Show the map and get an OK. Cutting here is the cheapest saving there is.

## Step 3 - MCP preflight and one fact sheet

1. Confirm the MCP answers: one search, one page read. Note its limits (no account access, region coverage, page dates).
   No server, or sign-in needed: ask the learner; otherwise use official docs directly and say so in the README.
2. Collect every changing claim the days need in `docs/superpowers/research/FACTS.md`, one row each:
   `id | claim (short) | source URL | read on | status: confirmed / check / blog-only | used on day`.
   Search and read in batches by topic. Save the conclusion, not the page: pasted pages fill every later context.
3. Include prices, quotas, versions, CLI flags, provider arguments, propagation times, and anything announced in the
   last 12 months: new launches are what old knowledge gets wrong.
4. One reviewer re-reads the risky rows (costs, deletion, security, recent changes). Fix, then **freeze** the sheet.
5. Writers cite fact ids and may not add facts. A missing fact is a request to the controller, not a guess.

Unresolved facts stay `check` and become the live-run list. Do not keep hunting for them.

## Step 4 - Pilot, then freeze

Write the first day (plus Day 0 pre-flight if the path has one, and the shared layer they need) alone. Review once, fix, show the learner the shape. Then freeze the day
template, script style and names in one `CONSTRAINTS.md` (under 120 lines, no history). Nothing else runs before this.

## Step 5 - First runnable slice, tried by the learner

Choose the **first small runnable slice** for this path (usually the first 1-3 days) and agree it at the size gate. Write any
slice days beyond the pilot right after it, as the first batch:

| Path type | Slice | Who runs it |
|---|---|---|
| Cloud account | the first days that touch the account, up to one small stack | the learner |
| Local tools (Docker, Kubernetes, databases) | the first labs on the laptop | the learner; the controller may run local parts with an OK |
| Mostly theory | one day's exercises and self-check (level, time, format) | the learner |

Hand it over with exact commands, expected cost (if any), teardown (if anything is created) and a "paste this back" block.
Fix what breaks, update FACTS.md, then build the rest. If the learner declines, continue, but label every lab nobody ran
"not run" and keep the list of live checks short and ordered.

## Step 6 - Build in batches

- **Group by shared files** (2-3 days per batch). No two writers edit the same file.
- **Short briefs:** task, file list, CONSTRAINTS.md, FACTS rows. Not the spec, not the history.
- **Fresh agent for each fix round.** Resuming a writer re-reads its whole history on every turn. Resume only for a
  one-line follow-up.
- **Cheap model writes, strong model reviews** (learner's standing rule). Scoped re-reviews use the mid tier.
- One scratch folder per agent; no background jobs, no kill by pattern, no package downloads without an OK. A denied
  call stops that action and is reported: never resent in another form. No git in agents.

## Step 7 - Tooling: reuse, don't grow

- Start from existing checkers: `aws_devops_sre/operator/labs/tests/track.sh` (links, secrets, syntax, json, yaml, Terraform
  fmt/validate/test) and `r54scan.sh` (comments in pasteable blocks). They are AWS-track specific, so copy
  the parts you need; do not extend the originals.
- Write automated tests **only** for scripts that can spend money, delete things, or act on the wrong account/cluster.
  Everything else gets `bash -n`, `terraform validate`, and a read-through.
- **Line budget:** test and checker lines stay under the lesson lines. Over it: stop adding.
- A checker that fails on many files is usually wrong itself. Fix it once or delete the check.

## Step 8 - Reviews and the fix cap

Per batch: **one** review, **one** fix round, one scoped re-review of that fix. Severity decides:

| Finding | Action |
|---|---|
| Breaks a lab, costs money, deletes data, wrong account, secret leak, teaches something false | fix now; a second round is allowed for these only |
| Anything else (wording, style, test gaps, rare corner cases) | `ENHANCEMENTS.md`, no round |

Reviewers get the severity rule in their brief, and report at most 10 findings. Still blocked after the second round: cut
the feature or mark it "not verified", and move on. One final review of the whole path, one fix wave, done.

## Step 9 - Verify, hand off, learn

1. On a clean copy: checkers, links, secrets scan, validate. Quote real output. Say what was **not** run.
2. Tear down the scratch branch (`skill.md`, Phase 0). Leave everything uncommitted on master.
3. Hand off: what to run first, ordered live checks, costs, known gaps, disclosures.
4. **Append to `LESSONS.md`** (template inside it) and correct any number in this file that the run proved wrong.
   Where the Claude Code transcripts are readable, measure (agents, output tokens, share spent after first drafts, lines
   of tests vs lessons); otherwise write "not measured". Never estimate and call it a measurement.

## Red flags - stop and check the budget

| Thought | Reality |
|---|---|
| "One more round will make it clean" | On the 2026-11 run about half the output came after first drafts. Check severity, then stop. |
| "The checker needs its own tests" | Only if it guards money, deletion or accounts. |
| "I'll add a day for completeness" | Ask. Extra days are the learner's call. |
| "Each writer should research its own topic" | Same pages read many times, facts that disagree. Use FACTS.md. |
| "It's nearly done, skip the budget check" | That is exactly when an overrun grows. |

## Checklist

- [ ] `LESSONS.md` and `LEARNER_PROFILE.md` read; questions asked in one round (at most 5, with defaults)
- [ ] Size chosen; budget and stop rule written in the ledger
- [ ] Roadmap map approved; overlap linked, not rewritten
- [ ] MCP preflight done; FACTS.md reviewed and frozen
- [ ] Short spec (under 150 lines) approved; plan lists files per batch
- [ ] Pilot accepted; CONSTRAINTS.md frozen
- [ ] First runnable slice tried, or declined and labelled
- [ ] Batches: 1 review + capped fixes; leftovers in ENHANCEMENTS.md
- [ ] Clean-copy verification quoted; handoff and teardown done
- [ ] LESSONS.md appended
