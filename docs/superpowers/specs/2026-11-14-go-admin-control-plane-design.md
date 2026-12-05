# Design: Go Headless Admin & Microservices Control Plane

**Date:** 2026-11-14  
**Status:** Reviewed (ready for human approval)  
**Target Project Path:** `/Users/hunghd/git_clone/go_admin`  
**Inspiration:** `/Users/hunghd/setel_github/web-admin` (platform core primitives) adapted for neo/digital bank standards (e.g., Nubank, GoTyme)

---

## 1. Intent, Delivery Mode & Why

This project serves two goals simultaneously:
1. **Hands-on Go engineering mastery:** Practice production-grade Go patterns—interface-driven module boundaries, lock-free concurrency (`atomic.Pointer`), goroutine fan-out (SSE), transactional outbox + PostgreSQL `LISTEN/NOTIFY`, deterministic consistent hashing, and race-tested integration tests.
2. **Reusable company foundation:** Build a modest, general-purpose, headless **Central Admin & Control Plane** in Go that can later serve as the operational backbone for a microservices system—especially in regulated domains like digital/neobanking.

### Collaboration & Delivery Mode
- **Guided Implementation Exercise:** The AI designs, produces the step-by-step implementation plan, observes progress, and validates/reviews code and tests; **the human partner writes the Go implementation step by step** as an active Go learning project.

### Lessons Carried Over from `web-admin`
`/Users/hunghd/setel_github/web-admin` is a large TypeScript/React micro-frontend (hosted in an Angular shell) that acts as a pure browser aggregator over ~60 microservices. Strip away its ~100 Setel-specific domain UIs, and its reusable platform core consists of:
- Session/JWT auth and OIDC integration (`auth.context.ts`)
- Granular RBAC permissions gating routes, menus, and PII unmasking (`roles.type.ts`, `HasPermission.tsx`)
- Multi-enterprise/scope switching (`CURRENT_ENTERPRISE`) and environment isolation (`dev` / `staging` / `prod`)
- Maker-checker approval rules and request queues (`approval-rules`, `approval-requests`)
- Structured before/after audit trail diffs (`audit-trail`)
- Dynamic variables & targeted rollout engine (`variables`: `constraints`, `distributions`, `variants`, `targets`)
- Header-based pagination (`X-Total-Count`, `X-Page`, `X-Per-Page`, `X-Pages-Count`)

Because `web-admin` has no backend of its own, this Go project flips the center of gravity: Go owns the self-contained admin core and control-plane engine directly, backed by PostgreSQL, with no browser UI in v1.

---

## 2. Goals, Non-Goals, and Anti-Goals

### Goals
- **Self-contained Go core (`/Users/hunghd/git_clone/go_admin`):** Single Go server binary + PostgreSQL (no mandatory Redis/Kafka in v1).
- **Extensible Module Registry:** Upcoming business modules register routes, permissions, approval executors, audit types, and UI-ready navigation metadata through one explicit contract.
- **Neobank-grade governance:**
  - Fine-grained RBAC with `(tenant_id, environment)` isolation and explicit PII `unmask` permission enforcement.
  - Full Maker-Checker (4-eyes, N-approver capable) workflow in `prod` covering flags, segments, business mutations (`customers`), and governance-critical IAM mutations (`approval_rules`, `prod` role bindings, `prod` SDK API keys).
  - Transactional, tamper-evident append-only audit trail with per-stream hash chains and before/after JSON diffs.
- **Microservices Control Plane:**
  - Feature toggles, dynamic config variables, A/B multivariate experiments, and targeted canary/percentage rollouts (`variables`-style rules + reusable user segments).
  - Versioned ruleset snapshots (`ETag` + monotonic version) streamed over SSE + polling fallback, consumed by a zero-bloat **Go client SDK (`pkg/flagclient`)** for local in-memory evaluation, plus a `POST /v1/sdk/evaluate` HTTP endpoint for non-Go services.
- **Proof-of-concept domain module (`customers`):** Validates permissions, PII masking/unmasking, pagination, audit diffs, environment partitioning, and maker-checker workflows end-to-end.

### Non-Goals (v1)
- Browser Web UI / frontend dashboard (API exposes `/v1/meta/bootstrap` so a future React or `templ` UI attaches cleanly).
- Proxying or aggregating 60+ external downstream microservices (BFF mode).
- Multi-node distributed consensus, Redis cluster, or Kafka/NATS infrastructure.
- Live `OIDCAuthenticator` implementation and mock-IdP test harness in v1 (`LocalJWTAuthenticator` ships first behind the `Authenticator` interface).
- Full core-banking ledger, payment processing, or visual DAG workflow builder.

### Anti-Goals
- **Flat CRUD monolith:** Hardcoding domain checks inside core handlers prevents clean company reuse.
- **Dual-write gaps:** Writing business changes and audit logs in separate transactions (audit loss on crash) or firing control-plane updates before DB commit.
- **Synchronous control-plane bottleneck:** Requiring every microservice request to wait on a network call to the admin server.
- **Accidental PII exposure:** Returning unmasked PII by default or omitting audit records when an admin unmasks customer data.
- **Cross-environment contamination or 4-eyes bypass:** Allowing `dev` writes to mutate `prod` rows, or letting a single `prod` admin disable `approval_rules` or self-grant roles.

---

## 3. Architectural Approach Selection

Three approaches were evaluated:

1. **Approach 1 — Modular Monolith with Module Registry & Transactional Event Bus *(Chosen)***  
   One Go binary (`cmd/server`) with strict `internal/platform` vs `internal/modules/<domain>` boundaries and PostgreSQL transactional outbox + `LISTEN/NOTIFY`.  
   - *Why chosen:* Maximizes Go architecture depth (clean interfaces, `atomic.Pointer` snapshot swaps, SSE fan-out, ACID business+audit+outbox writes) with minimal operational footprint. Modules remain decoupled enough to extract into separate services later.
   - *Trade-off:* Admin authoring and SDK snapshot serving share one process in v1 (hot-path SDK reads stay lock-free in memory).

2. **Approach 2 — Split Admin Server & Edge Streamer (+ Redis)**  
   Separate `cmd/admin` and `cmd/edge` binaries synchronized via PostgreSQL + Redis Pub/Sub.  
   - *Why rejected for v1:* Premature operational complexity (Redis + two processes + distributed invalidation edge cases) before core domain features exist.

3. **Approach 3 — Microkernel with Out-of-Process gRPC Plugins**  
   Core runs gRPC host; modules run as `hashicorp/go-plugin` subprocesses.  
   - *Why rejected:* Breaks single-DB-transaction guarantees across business mutations, audit logs, and approvals, and adds heavy RPC serialization overhead.

---

## 4. Repository & Package Layout (`/Users/hunghd/git_clone/go_admin`)

```text
/Users/hunghd/git_clone/go_admin/
├── go.mod
├── cmd/
│   ├── server/                 # Main Go server (wiring, HTTP server, background workers, graceful shutdown)
│   └── demo-service/           # Small example microservice using pkg/flagclient to demonstrate live canary/A-B eval
├── pkg/
│   ├── eval/                   # Pure Go deterministic targeting & consistent-hashing evaluation engine (shared by server & SDK)
│   └── flagclient/             # Public Go SDK for microservices (SSE stream + ETag poll + local atomic snapshot cache)
├── internal/
│   ├── platform/
│   │   ├── config/             # Typed env/file configuration & validation
│   │   ├── db/                 # pgx pool, transaction helper (WithTx), migration runner
│   │   ├── httpkit/            # Request ID, structured logging, error envelope, pagination headers, idempotency
│   │   ├── auth/               # Authenticator interface (LocalJWT in v1; OIDC-ready), API key auth for SDKs
│   │   ├── scope/              # Global vs (tenant_id, environment) context extraction and validation
│   │   ├── rbac/               # Permission registry, role checks, PII masking helpers
│   │   ├── audit/              # Transactional append-only audit logger + per-stream hash chain + diff builder
│   │   ├── approvals/          # Maker-checker rule matcher, request queue, decision engine, executor registry
│   │   ├── outbox/             # Transactional outbox table + LISTEN/NOTIFY + polling dispatcher -> in-process bus
│   │   └── registry/           # Module interface, startup wiring, navigation/capability aggregator
│   └── modules/
│       ├── iam/                # Tenants, admin users, roles, scoped role bindings, SDK API keys
│       ├── flags/              # Feature flags, env variants, segments, targeting rules, snapshot compiler, SSE hub, /evaluate
│       └── customers/          # Modest neobank proof-of-concept domain (env-isolated, masked PII, unmask audit, maker-checker)
└── migrations/                 # Sequential SQL migrations (ordered, idempotent)
```

### Why This Layout
- **`pkg/eval` shared between server and SDK:** Ensures zero semantic drift between local SDK evaluation (`pkg/flagclient`) and server-side `/v1/sdk/evaluate` or preview endpoints.
- **`internal/platform` vs `internal/modules`:** Enforces a hard one-way dependency rule—modules depend on `platform` contracts, never on each other directly (cross-module reactions happen via `approvals` executors or `outbox` events).
- **`pkg/` vs `internal/`:** Follows standard Go visibility rules so external company microservices can import `pkg/flagclient` without coupling to internal server code.

---

## 5. Component Designs & Architectural Rationale

### 5.1 Module Registry & Extensibility Contract (`internal/platform/registry`)

**Design:**
Every feature module implements a small, explicit interface:

```go
type Module interface {
    Name() string
    Permissions() []rbac.PermissionDef
    Navigation() []NavGroup // UI-ready metadata (mirrors web-admin menus-config.ts)
    ApprovalActions() []approvals.ActionDef
    RegisterRoutes(r httpkit.Router, deps PlatformDeps)
}
```

At startup (`cmd/server`), `registry.App` collects all registered modules, validates there are no duplicate permission keys, route prefixes, or approval action keys, seeds/syncs declared permissions into the `permissions` catalog table, registers approval executors with the `approvals` engine, and mounts routes under `/v1/...`. It also exposes `GET /v1/meta/bootstrap`, returning the authenticated admin's effective permissions, available tenants/environments, and permission-filtered `Navigation` tree.

**Why choose this architecture:**
- **Open-Closed extensibility:** Adding a future company module (e.g., `loans`, `cards`, `kyc`) requires implementing one package and adding one line in `cmd/server` wiring—zero edits to auth, RBAC, audit, or approval core code.
- **Explicit wiring over `init()` magic:** Go `init()` side-effect registration hides dependency order and complicates unit testing. Explicit constructor injection makes dependencies visible, testable, and panic-safe at startup.
- **Future UI readiness without building a UI:** Exposing `/v1/meta/bootstrap` replicates `web-admin`'s dynamic permission-filtered sidebar and enterprise switcher cleanly as data.

---

### 5.2 Authentication, Multi-Scope Context & RBAC (`internal/platform/auth`, `scope`, `rbac`)

**Design:**
Two distinct authentication planes:
1. **Human Admin Plane (`/v1/auth/...`, `/v1/meta/...`, `/v1/admin/...`):**
   - Behind an `Authenticator` interface (`Authenticate(ctx, token) (*Principal, error)`).
   - **v1 implementation `[Design Call]`:** `LocalJWTAuthenticator` using Argon2id password hashing, short-lived EdDSA/RS256 JWT access tokens, and revocable refresh tokens stored hashed in PostgreSQL.
   - **OIDC readiness `[Design Call]`:** `admin_users` carries nullable `password_hash`, `auth_provider` (default `'local'`), and `external_subject` so an `OIDCAuthenticator` (e.g., WSO2 Identity Server / Keycloak) can be added post-v1 with zero schema breaking changes.
2. **Machine / Microservice Control Plane (`/v1/sdk/...`):**
   - Scoped **API Keys** (`cp_<env>_<prefix>_<secret>`), stored as SHA-256 hashes bound to `(tenant_id, environment, scopes[])` such as `flags:read` or `flags:evaluate`.

**Global vs. Scoped Route Split `[Design Call]`:**
- **Public auth routes:** `POST /v1/auth/login`, `POST /v1/auth/refresh`, `POST /v1/auth/logout` (no JWT or scope headers).
- **Global authenticated routes (no `X-Tenant-ID` / `X-Environment` headers required):**
  - `GET /v1/meta/bootstrap` (returns principal info, accessible `(tenant, environment)` pairs, and global/scoped permissions)
  - `GET/POST/PATCH /v1/admin/tenants/*`
  - `GET/POST/PATCH /v1/admin/roles/*`, `GET /v1/admin/permissions`
  - `GET/POST/PATCH /v1/admin/users/*` (base admin identity lifecycle)
  - `GET /v1/admin/audit-logs/verify` (accepts optional `tenant_id` + `environment` query params; defaults to `platform:global` stream)
- **Scoped authenticated routes (require valid `X-Tenant-ID` and `X-Environment`: `dev` | `staging` | `prod`):**
  - `/v1/admin/flags/*`, `/v1/admin/segments/*`
  - `/v1/admin/approvals/*`, `/v1/admin/approval-rules/*`
  - `/v1/admin/customers/*`
  - `/v1/admin/sdk-keys/*`
  - `/v1/admin/users/{id}/role-bindings` (binding a role to a `(tenant_id, environment)` scope, or global binding via global route)
  - `GET /v1/admin/audit-logs` (scoped to header stream unless caller has global audit permission and requests `platform:global`)

**Multi-Scope & `global` Role Binding Semantics `[Design Call]`:**
- `user_role_bindings` has nullable `(tenant_id, environment)`:
  - **Scoped binding:** `(tenant_id, environment)` both non-null — grants role permissions only within that scope.
  - **Global binding:** `tenant_id IS NULL AND environment IS NULL` — grants platform-wide permissions (`tenants:*`, `roles:*`, `users:*`). Only a role marked `is_super_admin = true` (e.g., seeded `platform_super_admin`) cascades global bindings as a wildcard across all existing and newly created tenants/environments; normal global roles only cover global platform routes.
- **Environment Isolation Rule:** Every scoped module table (`flags`, `flag_environments`, `segments`, `customers`, `approval_rules`, `approval_requests`, `sdk_api_keys`) partitions its data by `(tenant_id, environment)` so `dev` experimentation never touches `prod` data in the shared standalone database. (In future multi-deployment production setups, a deployed instance can run with a single allowed environment, e.g., `prod`.)

**RBAC & Field-Level PII Masking:**
- `rbac.Require(perm)` middleware guards endpoints.
- Handlers/services check `rbac.Can(ctx, "customers:pii:unmask")` to decide whether to return masked PII (`j***@bank.com`, `+60******89`, `******1234`) or plaintext. Calling `POST /v1/admin/customers/{id}/unmask` requires `customers:pii:unmask`, a non-empty `reason`, and writes a mandatory `customer.pii.unmasked` audit entry.

**Why choose this architecture:**
- **Separating Admin JWTs from SDK API Keys:** Microservices run 24/7 and need revocable, environment-pinned credentials without human login flows or over-privileged user tokens.
- **Full `(tenant_id, environment)` partitioning in DB:** Matches `web-admin`'s strict separation of `dev`/`staging`/`prod` while letting one self-contained local server safely demonstrate immediate `dev` changes alongside `prod` 4-eyes enforcement.
- **Service-enforced PII masking:** In digital banking, RBAC cannot stop at route level; sensitive fields must default to masked even when a user has general `read` access.

---

### 5.3 Tamper-Evident Audit Trail (`internal/platform/audit`)

**Design:**
An append-only `audit_logs` table capturing:
- Stream & ordering **`[Design Call]`**: `stream_key` (`"<tenant_id>:<environment>"` for scoped events, `"platform:global"` for unscoped auth/tenant/role events) + monotonic `seq` (`BIGINT`) with `UNIQUE(stream_key, seq)`.
- Identity & context: `id` (UUIDv7/ULID), `occurred_at`, `tenant_id` (nullable), `environment` (nullable), `actor_id`, `actor_email`, `actor_type` (`admin` | `system` | `approval_execution`), `approver_ids[]` (populated when executed via maker-checker)
- Traceability: `request_id`, `ip_address`, `user_agent`, `reason`
- Change payload: `action`, `resource_type`, `resource_id`, `old_values` (JSONB), `new_values` (JSONB), `diff` (JSONB)
- Integrity chain: `prev_hash`, `entry_hash` (`SHA-256(prev_hash || seq || canonical_payload)`).

Inside `audit.RecordTx(ctx, tx, entry)`:
1. Acquires `SELECT pg_advisory_xact_lock(hashtext(stream_key))` within `tx`.
2. Reads the current max `seq` and `entry_hash` for `stream_key` (or genesis hash if empty).
3. Redacts sensitive keys (`password`, `password_hash`, `token`, `secret`, `api_key`) before serialization.
4. Inserts `(stream_key, seq + 1, prev_hash, entry_hash, ...)` inside the **exact same `pgx.Tx`** as the domain mutation or approval transition.

`GET /v1/admin/audit-logs/verify` (gated by `audit:verify`) walks the requested stream in `seq` order and recomputes each `entry_hash` to verify chain continuity.

**Why choose this architecture:**
- **Transactional co-location:** Asynchronous or post-commit HTTP middleware logging risks losing audit records on crashes or recording failed mutations. Writing inside `tx` guarantees 1:1 consistency.
- **Per-stream advisory lock + `seq`:** Prevents cross-tenant write serialization while keeping concurrent commits within a stream strictly ordered and deterministically verifiable, and cleanly accommodates unscoped auth/IAM events on `platform:global`.

---

### 5.4 Maker-Checker (4-Eyes) Approval Engine (`internal/platform/approvals`)

**Design:**
Modeled on `web-admin`'s `approval-rules` + `approval-requests`, generalized for any module:
- **`approval_rules`:** `(id, tenant_id, environment, action_key, min_approvers, required_roles[], expiry_duration, status: active|disabled, version)`.
- **`approval_requests`:** `(id, tenant_id, environment, action_key, resource_type, resource_id, target_version, payload_json, diff_preview, reason, maker_id, status: pending|approved|rejected|cancelled|expired|executed, required_approvals, current_approvals, expires_at)`.
- **`approval_decisions`:** `(id, request_id, approver_id, decision: approve|reject, remark, decided_at)` with `UNIQUE(request_id, approver_id)` and DB check `approver_id != maker_id`.

**Governed Action Matrix (Full Neobank Governance in `prod`):**
In `dev` (and `staging` by default unless configured), rules are disabled/absent so mutations execute immediately; in `prod`, seeded active `approval_rules` (`min_approvers = 1` or configurable) govern:
- **`flags` module:** `flag.env.toggle`, `flag.env.update_config` (variants, defaults, targeting rules), `flag.segment.upsert`, `flag.segment.delete`
- **`customers` module:** `customer.freeze`, `customer.unfreeze`, `customer.limit.update`
- **`iam` / governance protection:** `approval_rule.upsert`, `approval_rule.toggle_status`, `iam.role_binding.grant_prod`, `iam.role_binding.revoke_prod`, `iam.sdk_key.create_prod`, `iam.sdk_key.revoke_prod`

**Execution Flow:**
1. A module calls `approvals.SubmitOrExecute(ctx, tx, RequestInput{ActionKey, ResourceID, TargetVersion, Payload, DiffPreview, Reason})`.
2. Engine checks `approval_rules` for `(tenant_id, environment, action_key)`:
   - **No active rule:** Invokes the registered `ApprovalExecutor` inside `tx`, audits immediately, returns `200 OK` / `201 Created`.
   - **Active rule:** Persists `approval_request` as `pending`, writes `approval.requested` audit entry, returns `202 Accepted` with request details.
3. When checkers call `POST /v1/admin/approvals/{id}/decisions`:
   - Enforce `checker != maker`, checker holds `required_roles`, request is `pending` and not expired, and checker hasn't already voted.
   - On reaching `min_approvers` approvals, inside one transaction: lock request row (`SELECT ... FOR UPDATE`), invoke `ApprovalExecutor.Execute(ctx, tx, payload)` (verifying `target_version` optimistic lock so stale approvals fail safely with `409 Conflict` instead of overwriting newer state), mark `executed`, and write audit log with both `maker_id` and `approver_ids[]`.

**Why choose this architecture:**
- **Centralized state machine + typed domain executors:** Avoids duplicating approval queues, self-approval guards, expiration, and optimistic version checks across every module.
- **Governing `approval_rules` and `prod` IAM changes too:** Prevents a single compromised or rogue `prod` admin from disabling 4-eyes rules or granting themselves approval roles to bypass governance.
- **Optimistic version check on execution:** Eliminates stale-approval overwrites in concurrent operations.

---

### 5.5 Feature Toggle, Canary & A/B Control Plane (`internal/modules/flags` & `pkg/eval`)

**Design:**
Modeled on `web-admin`'s `variables` domain (`types.ts` & `const.ts`), adapted for server-side microservice control:

- **Flag Definition (`flags`):** `(id, tenant_id, key, name, description, value_type: boolean|string|number|json, tags[], is_archived)` — defines the shared contract (`key` and `value_type`) across environments in a tenant.
- **Per-Environment State (`flag_environments`) `[Design Call]`:** `(id, flag_id, tenant_id, environment, enabled, variants_json, default_on_variation, default_off_variation, version)`. Variants live per environment so tweaking a JSON payload or adding an A/B variant in `dev` never leaks into `prod`.
- **Reusable Segments (`segments`):** Named user cohorts per `(tenant_id, environment)` containing `included_user_ids[]`, `excluded_user_ids[]`, attribute `constraints[]`, and `version`.
- **Targeting Rules (`targeting_rules`, ordered by `priority`) `[Design Call]`:**
  - Updated atomically as an ordered whole-ruleset list tied to `flag_environments.version` (clean priority reordering, atomic validation, and readable maker-checker diffs).
  - `constraints[]`: `{attribute, operator, value}` supporting `eq`, `neq`, `in`, `not_in`, `contains`, `not_contains`, `semver_eq`, `semver_gt`, `semver_gte`, `semver_lt`, `semver_lte`, `segment_in`, `segment_not_in`.
  - `distributions[]`: `{variant_key, weight}` (basis points `0..10000`, summing to `10000`, supporting both 50/50 A/B experiments and e.g. 5% canary / 95% control) + configurable `bucket_by` attribute (defaults to `user_id`).

**Deterministic Evaluation (`pkg/eval`):**
1. If flag missing, archived, or `!enabled` -> return `default_off_variation` (reason: `FLAG_DISABLED`).
2. Iterate `targeting_rules` by ascending `priority`:
   - Evaluate all `constraints` (AND semantics) against `EvalContext{UserID, Attributes, Segments}`.
   - On first match: compute `bucket = fnv1a32(flag.Key + ":" + bucketValue) % 10000` (0.01% granularity). Walk cumulative `distributions` weights to pick `variant_key` (reason: `TARGET_MATCH`). If `bucketValue` is missing and the rule splits across multiple variants, skip rule or fall back deterministically (documented in `pkg/eval`).
3. If no rule matches -> return `default_on_variation` (reason: `DEFAULT_ON`).

**Snapshot Compiler & In-Memory Store:**
- Whenever a flag or segment changes (directly or via maker-checker execution), an outbox event triggers `SnapshotCompiler.Rebuild(tenantID, env)`.
- Compiler builds a self-contained immutable `CompiledSnapshot` (all active flags + referenced segments + monotonic `version` + SHA-256 `etag`), saves it in `flag_snapshots`, swaps `*atomic.Pointer[CompiledSnapshot]` in memory, and notifies the **SSE Hub**.
- **Endpoints:**
  - `GET /v1/sdk/snapshots`: returns current `CompiledSnapshot` (supports `If-None-Match` -> `304 Not Modified`).
  - `GET /v1/sdk/stream`: SSE stream pushing `event: snapshot_updated\ndata: {"version":42,"etag":"..."}` (plus periodic heartbeat comments).
  - `POST /v1/sdk/evaluate`: evaluates one or batch flag keys for a given `EvalContext` directly from the in-memory `atomic.Pointer` snapshot (zero DB hits).

**Why choose this architecture:**
- **`atomic.Pointer[CompiledSnapshot]`:** Gives wait-free, race-free concurrent reads across thousands of goroutines without mutex contention during snapshot rebuilds.
- **Environment-scoped variants + whole-ruleset updates:** Prevents cross-environment variant breakage and makes maker-checker rule diffs clear and atomic.
- **Deterministic `fnv1a32` bucketing with 0.01% resolution:** Enables gradual 0.1% / 1% / 5% / 25% / 100% neobank canary ramps where every microservice routes the *same* customer consistently without sticky sessions or Redis.

---

### 5.6 Transactional Outbox & In-Process Event Bus (`internal/platform/outbox`)

**Design:**
- `outbox_events` table: `(id, event_type, tenant_id, environment, payload_json, created_at, processed_at)`.
- Domain mutations insert an outbox row inside the same `pgx.Tx` and emit `SELECT pg_notify('outbox_events', event_id)`.
- A background worker (managed by `errgroup` + graceful `ctx` cancellation) listens via `pgconn.WaitForNotification` AND runs a safety-net poll interval (e.g., 5s), claiming unprocessed rows with `FOR UPDATE SKIP LOCKED`, dispatching to registered subscribers (`SnapshotCompiler`), and marking `processed_at`.

**Why choose this architecture:**
- **Eliminates silent drift between DB and in-memory control plane:** Even if the server crashes immediately after committing an approved flag update, the poller drains the outbox row on restart and rebuilds the snapshot.
- **`LISTEN/NOTIFY` + `SKIP LOCKED`:** Delivers sub-10ms live propagation in normal operation with zero external broker dependencies.

---

### 5.7 Go Client SDK (`pkg/flagclient`)

**Design:**
A standalone package importable by any company Go microservice:
- `client, err := flagclient.New(flagclient.Config{BaseURL, APIKey, PollInterval, StreamEnabled, Logger})`
- `err := client.Start(ctx)` — performs initial snapshot fetch (with optional fallback behavior), launches background goroutine managing SSE connection with exponential backoff + jitter and ETag poll fallback, and swaps an internal `atomic.Pointer[eval.Snapshot]`.
- Typed evaluation API: `Bool`, `String`, `Number`, `JSON`, and `Evaluate` (returning `VariantKey`, `Reason`, `RulePriority`, `SnapshotVersion`).
- `Close(ctx)` — cancels background workers and drains cleanly.

**Why choose this architecture:**
- **Resilience first:** Microservices evaluate flags in nanoseconds from memory and survive control-plane restarts unaffected.
- **Fail-safe defaults:** Unknown flags or uninitialized clients cleanly return caller-supplied fallbacks with explicit `Reason` metadata.

---

### 5.8 Proof-of-Concept Module: `customers` (`internal/modules/customers`)

**Design:**
A focused neobank customer directory demonstrating every platform capability:
- Entity: `(id, tenant_id, environment, external_ref, full_name, email, phone, national_id, kyc_tier, status: active|frozen|closed, daily_transfer_limit_cents, version, created_at, updated_at)` with `UNIQUE(tenant_id, environment, external_ref)`.
- Endpoints (all scoped by `X-Tenant-ID` + `X-Environment`):
  - `GET /v1/admin/customers` — paginated (`page`, `per_page`, filters by `status`, `kyc_tier`, `q`), returning standard `web-admin`-style pagination headers (`X-Total-Count`, `X-Page`, `X-Per-Page`, `X-Pages-Count`) alongside JSON `{items, pagination}`.
  - `GET /v1/admin/customers/{id}` — masked PII by default unless `customers:pii:unmask` applies or explicit unmask is called.
  - `POST /v1/admin/customers/{id}/unmask` — requires `customers:pii:unmask` + `reason`, logs `customer.pii.unmasked` audit event, returns unmasked PII.
  - `POST /v1/admin/customers/{id}/freeze`, `POST /v1/admin/customers/{id}/unfreeze`, `PATCH /v1/admin/customers/{id}/limits` — routed through `approvals.SubmitOrExecute` (immediate in `dev`, maker-checker in `prod`), updating `version` optimistically and recording before/after audit diffs.

**Why choose this architecture:**
- Proves the `Module` interface end-to-end across RBAC, PII unmasking, environment isolation, pagination conventions, maker-checker approvals, optimistic locking, and audit diffs before scaling to more company modules.

---

## 6. Cross-Cutting HTTP & API Conventions

- **Routing:** Go 1.22+ `net/http.ServeMux` (`GET /v1/...`, path params via `r.PathValue(...)`) + composable `func(http.Handler) http.Handler` middleware stack (`RequestID -> PanicRecovery -> StructuredAccessLog -> Auth -> Scope (on scoped routes) -> RBAC`).
- **Error Envelope:** Uniform JSON `{ "error": { "code": "...", "message": "...", "request_id": "...", "details": ... } }`.
- **Idempotency:** Optional `Idempotency-Key` header support on mutation & approval decision endpoints (stored scoped to `(actor_id, method, path, key)` with payload hash check) to guard against retries in financial ops.
- **Pagination:** Supports `page` + `per_page` (capped max, e.g., 100), returning both JSON metadata and `X-Total-Count`, `X-Page`, `X-Per-Page`, `X-Pages-Count` headers (preserving `web-admin`'s contract).

---

## 7. Core PostgreSQL Schema Overview

- **IAM & Scope:** `tenants`, `admin_users` (with OIDC-ready `auth_provider`/`external_subject`), `roles`, `permissions`, `role_permissions`, `user_role_bindings` (nullable `tenant_id`, `environment`), `refresh_tokens`, `sdk_api_keys` (`tenant_id`, `environment`)
- **Governance:** `audit_logs` (`stream_key`, `seq`, `prev_hash`, `entry_hash`), `approval_rules` (`tenant_id`, `environment`), `approval_requests` (`tenant_id`, `environment`), `approval_decisions`, `idempotency_keys`
- **Outbox:** `outbox_events`
- **Control Plane (`flags`):** `flags` (`tenant_id`), `flag_environments` (`tenant_id`, `environment`, `variants_json`, `version`), `segments` (`tenant_id`, `environment`), `targeting_rules`, `flag_snapshots` (`tenant_id`, `environment`, `version`, `etag`)
- **Sample Domain (`customers`):** `customers` (`tenant_id`, `environment`, `external_ref`, `version`)

---

## 8. Testing & Verification Strategy

- **Pure Unit Tests (`pkg/eval`, `internal/platform/approvals`, `rbac`, `audit`):**
  - Deterministic hashing stability, all constraint operators (`semver`, `segment`, `in`, `contains`), canary % distribution accuracy, `maker != checker` enforcement, stale `target_version` rejection, PII masking & audit secret redaction.
- **Integration Tests (Real PostgreSQL via Docker):**
  - End-to-end transaction tests proving domain mutation + audit log + outbox row commit atomically.
  - Approval flow in `prod` (202 Pending -> Checker Approve -> Executed + Audit + Snapshot Rebuild), including governance protection on `approval_rules` and `prod` role bindings.
  - Live `pkg/flagclient` test verifying initial ETag load, SSE push update on approved flag change, and fallback behavior when server stops.
- **Concurrency Verification:** All test suites run under `go test -race ./...`.

---

## 9. Left to the Builder (Implementation Decisions)

The implementation plan may settle these details without changing the design:
- SQL query tooling (`sqlc` vs hand-written `pgx/v5` queries) and migration CLI (`goose` vs `golang-migrate`).
- Exact password/JWT key generation commands and local `seed` CLI subcommand for bootstrapping the initial `platform_super_admin`, `prod` maker-checker seed rules, and `dev`/`staging`/`prod` scopes.
- Exact `cmd/demo-service` endpoint demonstrating `pkg/flagclient` canary/A-B output.
- Docker Compose configuration for local PostgreSQL + server runbook.
