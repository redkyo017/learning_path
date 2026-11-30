# Lessons from past path builds

Read this before building a path; append one entry (about 10 lines) after each. Newest first. Numbers must be measured
from transcripts or the repo, otherwise write "not measured".

## Entry template

    ## YYYY-MM-DD - <path> (<size>)
    Asked / delivered: <days, scope>
    Cost: <agents, output tokens, hours; or "not measured">   Budget: <agreed>   Overrun: <why>
    After-first-draft share: <%>   Test vs lesson lines: <n / n>
    Reviews that earned their place: <findings that would have hurt>
    Waste: <what to not do again>
    Live run: <who, days, what broke; or "not run">
    Change to the skill: <rule added or number corrected>

## 2026-11-30 - aws_devops_sre/operator (no size agreed; in practice: deep)

Asked / delivered: 7 days at 3 h/day (or a recommended number) / 9 core days plus Day 0 and 2 optional, approved at spec review.
Cost: 111 agents, about 4.6M output tokens, about 544M cached context tokens re-read, two sessions of about 8h20 and
3h35 elapsed. No budget was agreed.
After-first-draft share: about 50% of output, 56% of re-reads (upper bound: includes some additions and restarts).
Re-reviews: 52 of 111 agents, about 15% of output. Main session: about 8%.
Test vs lesson lines: 8,785 in `labs/tests` / 4,010 in `content`.
Reviews that earned their place: Day 7 check queried the wrong security groups; overlapping-CIDR facts were outdated; a
Day 9 provider could use the wrong account; false statements in scoring keys.
Waste: up to 5 fix rounds per task; a checker needing 5 rounds; tests for helpers; long resumed writers (the three largest
re-read about 29-32M tokens each).
Live run: not run. No AWS, Docker, Kubernetes or k6 run, so whether the labs work is still unknown.
Change to the skill: `skill_roadmap_mcp.md` created (size gate, fact sheet, pilot, live slice, fix cap, line budget).
Untested: whether those rules save anything. The next run is the test.
