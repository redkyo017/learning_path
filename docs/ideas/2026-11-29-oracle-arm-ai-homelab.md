# Parked plan: AI homelab on an Oracle free-tier ARM VM

**Created:** 2026-11-29
**Status:** Parked. Roadmap only; not an approved design or implementation spec.
**Hardware:** Oracle Always Free Ampere A1, 1 OCPU, 12 GB RAM

## Resume here

1. Answer the open decision below.
2. Work through "Re-check before starting"; the facts there go stale.
3. Design one project at a time, starting with the first phase. Write its design and plan in
   `docs/superpowers/` and put the code in its own repo, as with `go_admin`.

**Open decision:** what should make this worth having after three months?

- **Daily use:** start with #1 (knowledge MCP), then #3 (study coach).
- **Preparation for MCP/AgentCore work:** go straight to #2 (MCP gateway).

The proposed default combines them: the phases below.

## Core idea

Use the VM as an always-on home for agents and MCP servers, and call a hosted LLM API for reasoning.
Do not run the main model on it: one core is too slow for agent loops. The 12 GB of RAM fits Postgres +
pgvector, a small embedding model, and several Go services.

## Candidate projects

Effort figures are rough, untested estimates.

| # | Build | Why | Effort |
|---|---|---|---|
| 1 | **Personal knowledge MCP** (Go): search over this repo, plus `save_note`, `quiz_me`, `log_progress` | Courses usable from Claude on any device | 2–3 days |
| 2 | **MCP gateway** (Go): OAuth, per-tool RBAC, rate limits, audit log, OpenAPI→MCP tools | Closest to WSO2/AgentCore work; portfolio piece | 1–2 weeks |
| 3 | **Study coach bot** (Telegram): spaced repetition for German, TOEFL, algorithms; LLM grading | Daily use | 3–4 days |
| 4 | **Scheduled research agent**: RSS, CVEs, AWS/WSO2/Go releases → deduplicate → digest | Low maintenance; queues and cost caps | 2 days |
| 5 | **Ops agent**: alerts, read-only logs, proposed fixes, approval before action | Agent safety; could reuse `go_admin` maker-checker design | 1–2 weeks |
| 6 | **LLM proxy**: budgets, caching, fallback, tracing | Protects API bill, but LiteLLM already does this | 3–5 days |

**Skip:** local chatbots, fine-tuning, GPU-style RAG stacks, large browser-agent fleets, heavy
self-hosted suites such as Dify.

## Proposed architecture

```text
Claude / phone ──HTTPS──> Caddy ──> Go MCP gateway (auth, RBAC, audit)
                                       ├─ knowledge MCP ─> Postgres + pgvector
Telegram <── study coach / digest ─────┤
                                       └─ hosted LLM API (with a spend cap)
```

## Phases

### Phase 0: VM foundation
- [ ] Complete "Re-check before starting"
- [ ] Harden SSH, firewall, automatic updates; run services as non-root
- [ ] Install Postgres and Caddy; set up a domain with TLS
- [ ] Nightly off-box backup, with one tested restore

**Done when:** a rebuilt VM can be restored from backup.

### Phase 1: Knowledge MCP, read-only (weekend 1)
- [ ] Index this repo's Markdown with Postgres full-text search
- [ ] Expose search and read tools over MCP
- [ ] Use from Claude Code over a private network (e.g. Tailscale); no public endpoint yet
- [ ] Add embeddings only if search quality needs them

**Done when:** Claude Code answers questions from the courses and cites the source files.

### Phase 2: Gateway slice (weekend 2)
- [ ] Add authentication, per-tool permissions, rate limits, and an audit log
- [ ] Only then expose it publicly and connect claude.ai
- [ ] Only then add write tools: `save_note`, `log_progress`

**Done when:** unauthenticated calls fail and every tool call is audited.

### Phase 3: Study coach (weekend 3)
- [ ] Set the LLM spend cap first
- [ ] Telegram bot restricted to my own account
- [ ] Spaced-repetition schedule in the same Postgres; `quiz_me` shares it

**Done when:** I have used it daily for two weeks.

### Later
#2 in full, then #4 or #5.

## Guardrails

- Hard monthly LLM spend cap before any scheduled agent runs.
- No single agent gets private data, untrusted web content, and outbound write access together.
- Secrets never go in this repo.

## Re-check before starting

Checked through search results on 2026-11-29, not by reading each full page.

- [ ] **Compute allowance:** July 2026 reporting says it was halved to 1,500 OCPU-hours and 9,000 GB-hours
      a month (about 2 OCPU / 12 GB), so a second free core may be available. Some Oracle pages still showed
      the old limits; check the console. [InfoQ](https://infoq.com/news/2026/07/oracle-cloud-free-tier-limits/)
- [ ] **Idle reclamation:** Oracle may reclaim idle Always Free instances. A secondary mirror gave 95th
      percentile CPU under 20% over 7 days as one criterion. Pay As You Go is believed (unverified) to avoid
      this; usage over the limits is billed. [Oracle docs](https://docs.oracle.com/en-us/iaas/Content/FreeTier/resourceref.htm)
- [ ] **Claude connectors:** they connect from Anthropic's cloud, so claude.ai needs a public server. Sources
      conflicted on Free-plan access. [Connectors](https://support.claude.com/en/articles/11175166)
- [ ] **MCP auth and transport:** OAuth or request headers were documented; required transport was not
      confirmed. [Authentication](https://claude.com/docs/connectors/building/authentication)
- [ ] **Local inference:** a 4-core A1 got about 10–15 tok/s on a 3B model; 3–4 tok/s on one core is an
      extrapolation. [Benchmark](https://quartoblog-52a.pages.dev/blog/tech/benchmark%20local%20llm)
- [ ] **LLM pricing and model choice:** not researched.
