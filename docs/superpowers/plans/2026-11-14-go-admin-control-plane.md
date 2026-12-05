# Go Headless Admin & Microservices Control Plane Implementation Plan

> **Execution Mode (Human-Guided Exercise):** Unlike autonomous subagent execution, **the human partner implements each task step by step** as a hands-on Go engineering exercise. The AI serves as architect, observer, and validator—reviewing each completed task's code, tests, and `go test -race` results before moving to the next task.

**Goal:** Build a self-contained, neobank-grade headless central admin server, PostgreSQL-backed governance core, and real-time feature-toggle/canary/A-B control plane with a reusable Go client SDK in `/Users/hunghd/git_clone/go_admin`.

**Architecture:** Modular monolith (`cmd/server`) with strict `internal/platform` vs `internal/modules` boundaries wired through an explicit `registry.Module` interface. Business writes, per-stream hash-chained `audit_logs`, maker-checker `approvals`, and `outbox_events` commit atomically inside single `pgx` transactions; PostgreSQL `LISTEN/NOTIFY` + `SKIP LOCKED` drives `SnapshotCompiler` updates into lock-free `atomic.Pointer[eval.Snapshot]` stores and SSE streams consumed by `pkg/flagclient`.

**Tech Stack:** Go (`1.22+` / `1.27` `net/http.ServeMux`), PostgreSQL 16 (`github.com/jackc/pgx/v5`), `golang.org/x/crypto/argon2`, `golang.org/x/sync/errgroup`, `github.com/golang-jwt/jwt/v5`, `github.com/google/uuid`, Docker Compose.

**Spec:** `docs/superpowers/specs/2026-11-14-go-admin-control-plane-design.md`

---

## Global Constraints

- Target repository path: `/Users/hunghd/git_clone/go_admin` (standalone Go module).
- Go `1.22+` standard library `net/http.ServeMux` and composable middleware (`func(http.Handler) http.Handler`); no heavy third-party web framework.
- PostgreSQL 16 as the sole external runtime dependency in v1 (no Redis or Kafka).
- Hard one-way dependency rule: `internal/modules/*` may import `internal/platform/*` and `pkg/eval`, never each other directly.
- Every scoped table (`flags`, `flag_environments`, `segments`, `customers`, `approval_rules`, `approval_requests`, `sdk_api_keys`) partitions data by `(tenant_id, environment)`.
- Business mutation + `audit.RecordTx` + `outbox.EnqueueTx` must commit inside the same `pgx.Tx`.
- Pagination contract matches `web-admin`: JSON `{items, pagination}` plus `X-Total-Count`, `X-Page`, `X-Per-Page`, `X-Pages-Count` headers.
- All test suites must pass under `go test -race ./...`.

## Review Focus

- **Cross-environment leakage on missing/invalid scope headers or unscoped queries:** Calling any scoped route without `X-Tenant-ID`/`X-Environment` or with an invalid environment (`qa`), or freezing/editing in `dev` and checking `prod`, must fail with `400`/`403` and never touch `prod` rows — pinned in Task 4 (`TestScopeMiddleware`) and Task 10 (`TestCustomersEnvironmentIsolation`).
- **Maker-Checker self-approval, stale `target_version`, or expired request execution:** A maker approving their own request, approving after a concurrent mutation bumped `version`, or approving past `expires_at` must be rejected (`403`/`409`/`410`) without executing — pinned in Task 7 (`TestApprovalGuardsAndOptimisticLock`).
- **Audit hash-chain break or secret leakage under concurrent writes:** Concurrent `audit.RecordTx` calls on the same `stream_key` must serialize via `pg_advisory_xact_lock`, keep sequential `seq` intact, redact `password`/`secret`/`token`/`api_key` keys, and detect any manual row tamper — pinned in Task 6 (`TestAuditConcurrencyAndTamperVerification`).
- **Feature-flag evaluation edge cases:** Empty `user_id` on a percentage split, malformed or pre-release SemVer strings (`"v1.2.0-rc1"`, `"bad"`), and disabled/archived flags must evaluate deterministically without panics — pinned in Task 2 (`TestEvaluateEdgeCases`).
- **SDK SSE disconnect, malformed event, and server outage fallback:** `pkg/flagclient` losing its SSE stream or receiving invalid JSON must preserve the last valid `atomic.Pointer` snapshot and recover via backoff + ETag polling — pinned in Task 11 (`TestFlagClientOutageAndReconnect`).

---

### Task 1: Project Scaffolding, Config, PostgreSQL Pool, Embedded Migrations & `httpkit`

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/go.mod`
- Create: `/Users/hunghd/git_clone/go_admin/docker-compose.yml`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/config/config.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/db/db.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/db/migrate.go`
- Create: `/Users/hunghd/git_clone/go_admin/migrations/001_init.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/httpkit/response.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/httpkit/middleware.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/httpkit/pagination.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/db/migrate_test.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/httpkit/httpkit_test.go`

**Interfaces:**
- Consumes: PostgreSQL 16 instance (`TEST_DATABASE_URL` or local Docker Compose).
- Produces:
  - `config.Load() (config.Config, error)`
  - `db.NewPool(ctx context.Context, dsn string) (*pgxpool.Pool, error)`
  - `db.WithTx(ctx context.Context, pool *pgxpool.Pool, fn func(pgx.Tx) error) error`
  - `db.MigrateUp(ctx context.Context, pool *pgxpool.Pool, fsys fs.FS) error`
  - `httpkit.WriteJSON(w http.ResponseWriter, status int, data any)`
  - `httpkit.WriteError(w http.ResponseWriter, r *http.Request, status int, code, msg string, details any)`
  - `httpkit.ParsePagination(r *http.Request) httpkit.PageRequest` (defaults `page=1`, `perPage=20`, max `100`)
  - `httpkit.WritePaginated(w http.ResponseWriter, status int, items any, total int64, req httpkit.PageRequest)`
  - `httpkit.RequestIDMiddleware`, `httpkit.RecoverMiddleware`, `httpkit.LoggingMiddleware`

- [ ] **Step 1: Initialize repo & write failing tests**
  Initialize `/Users/hunghd/git_clone/go_admin` (`git init`, `go mod init github.com/<you>/go_admin`, `docker-compose.yml` with `postgres:16-alpine`), and write `httpkit_test.go` (`TestWritePaginatedHeaders` asserting `X-Total-Count`, `X-Page`, `X-Per-Page`, `X-Pages-Count` and JSON `{items, pagination}`; `TestWriteErrorIncludesRequestID`) plus `migrate_test.go` (`TestMigrateUpIsIdempotent` running `MigrateUp` twice against PostgreSQL and checking `schema_migrations`).
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/httpkit/... ./internal/platform/db/...`
  Expected: FAIL (packages/functions undefined).
- [ ] **Step 3: Implement `config`, `db`, `migrations/001_init.sql`, and `httpkit`**
  Implement typed config loading from env vars, `pgxpool` setup + `WithTx` rollback-on-error/panic wrapper, embedded SQL runner tracking `schema_migrations` table inside a transaction per file, and `httpkit` JSON/pagination/middleware helpers.
- [ ] **Step 4: Run tests to verify pass**
  Run: `docker compose up -d postgres && TEST_DATABASE_URL=postgres://... go test -race ./internal/platform/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add . && git commit -m "chore: scaffold go_admin with config, pgx migrations, and httpkit"`

---

### Task 2: Pure Deterministic Evaluation Engine (`pkg/eval`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/pkg/eval/types.go`
- Create: `/Users/hunghd/git_clone/go_admin/pkg/eval/semver.go`
- Create: `/Users/hunghd/git_clone/go_admin/pkg/eval/eval.go`
- Test: `/Users/hunghd/git_clone/go_admin/pkg/eval/eval_test.go`

**Interfaces:**
- Consumes: Standard library only (`hash/fnv`, `encoding/json`, `strings`, `strconv`).
- Produces:
  - `eval.Snapshot`, `eval.Flag`, `eval.Segment`, `eval.Rule`, `eval.Constraint`, `eval.Distribution`, `eval.Context`, `eval.Result`
  - `eval.Reasons`: `FlagNotFound`, `FlagArchived`, `FlagDisabled`, `TargetMatch`, `DefaultOn`
  - `eval.Evaluate(snap *eval.Snapshot, flagKey string, ctx eval.Context) eval.Result`
  - `eval.Bucket(flagKey, bucketValue string) uint32` (returns `0..9999` via `fnv.New32a`)

- [ ] **Step 1: Write failing tests (including Review Focus edge cases)**
  Write `eval_test.go` covering:
  - `TestEvaluateFlagStates`: missing -> `FlagNotFound`, archived -> `FlagArchived`, `!Enabled` -> `DefaultOff` (`FlagDisabled`), enabled no rule match -> `DefaultOn`.
  - `TestEvaluateDeterministicCanaryDistribution`: 10,000 synthetic `user_id`s with `500/9500` basis-point split yields ~5% (`±1%`) and repeated evaluations for the same `user_id` return identical variants.
  - `TestEvaluateOperatorsAndSegments`: `eq`, `neq`, `in`, `not_in`, `contains`, `not_contains`, `segment_in` (respecting `excluded_user_ids` overriding `included_user_ids`), `segment_not_in`.
  - `TestEvaluateEdgeCases` *(Review Focus)*: empty `bucket_by` attribute on a multi-variant split rule skips percentage split safely to `DefaultOn` (never panics); SemVer `"1.2.0-rc.1"` vs `"1.2.0"` and malformed `"abc"` return `false` cleanly without panic.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./pkg/eval/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `pkg/eval`**
  Implement `types.go`, lightweight strict `semver.go` (major.minor.patch + optional pre-release comparison), and `Evaluate` (`fnv1a32(flagKey + ":" + bucketValue) % 10000` walking cumulative `distributions` weights summing to `10000`).
- [ ] **Step 4: Run tests to verify pass**
  Run: `go test -race -v ./pkg/eval/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add pkg/eval && git commit -m "feat(eval): add deterministic feature-flag and canary evaluation engine"`

---

### Task 3: Authentication Plane (`LocalJWTAuthenticator` + Scoped `SDKKeyAuthenticator`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/002_auth.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/types.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/password.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/local_jwt.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/api_key.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/middleware.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/auth/auth_test.go`

**Interfaces:**
- Consumes: `db`, `httpkit`.
- Produces:
  - `auth.Principal` (`UserID`, `Email`, `AuthProvider`, `TokenID`)
  - `auth.SDKPrincipal` (`KeyID`, `TenantID`, `Environment`, `Scopes`)
  - `auth.Authenticator` interface: `Authenticate(ctx context.Context, bearerToken string) (*auth.Principal, error)`
  - `auth.HashPassword(plain string) (string, error)` / `auth.VerifyPassword(plain, encoded string) (bool, error)` (Argon2id)
  - `auth.NewLocalJWTAuthenticator(pool *pgxpool.Pool, signingKey ed25519.PrivateKey, pubKey ed25519.PublicKey, ttl time.Duration) *auth.LocalJWTAuthenticator`
  - `auth.AdminMiddleware(a auth.Authenticator) func(http.Handler) http.Handler`
  - `auth.SDKMiddleware(v auth.APIKeyVerifier, requiredScope string) func(http.Handler) http.Handler`
  - `auth.PrincipalFromContext(ctx context.Context) (*auth.Principal, bool)` / `auth.SDKPrincipalFromContext(ctx context.Context) (*auth.SDKPrincipal, bool)`

- [ ] **Step 1: Write failing tests**
  Write `auth_test.go`:
  - `TestArgon2PasswordHashAndVerify`
  - `TestLocalJWTIssueVerifyAndRefreshRotation`: login issues EdDSA JWT + opaque refresh token; refresh rotates token; reusing an already-rotated refresh token revokes the token family and returns error.
  - `TestSDKAPIKeyAuthentication`: creates hashed `cp_prod_<prefix>_<secret>`, verifies valid key binds `(tenant_id, environment, scopes)`, rejects missing scope or revoked key.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/auth/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `002_auth.sql` and `internal/platform/auth`**
  In `002_auth.sql`, create `tenants`, `admin_users` (with nullable `password_hash`, `auth_provider DEFAULT 'local'`, `external_subject`), `refresh_tokens`, and `sdk_api_keys`. Implement Argon2id, `LocalJWTAuthenticator`, `APIKeyVerifier`, and context-injecting HTTP middlewares.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/auth/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/002_auth.sql internal/platform/auth && git commit -m "feat(auth): add Authenticator interface, LocalJWT, and scoped SDK API keys"`

---

### Task 4: Scope Context, RBAC Middleware & PII Masking (`internal/platform/scope`, `rbac`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/003_rbac.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/scope/scope.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/rbac/rbac.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/rbac/mask.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/scope/scope_test.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/rbac/rbac_test.go`

**Interfaces:**
- Consumes: `auth`, `db`, `httpkit`.
- Produces:
  - `scope.Scope` (`TenantID string`, `Environment string` in `{dev, staging, prod}`)
  - `scope.Middleware(checker scope.TenantChecker) func(http.Handler) http.Handler`
  - `scope.FromContext(ctx context.Context) (scope.Scope, bool)`
  - `rbac.PermissionDef` (`Key`, `Description`, `Module`, `Scoped bool`)
  - `rbac.Evaluator` (`LoadForRequest(ctx, userID, optionalScope) (rbac.PermissionSet, error)`)
  - `rbac.Middleware(eval rbac.Evaluator, scoped bool) func(http.Handler) http.Handler`
  - `rbac.Require(perm string) func(http.Handler) http.Handler`
  - `rbac.Can(ctx context.Context, perm string) bool`
  - `rbac.MaskEmail(s string) string`, `rbac.MaskPhone(s string) string`, `rbac.MaskNationalID(s string) string`

- [ ] **Step 1: Write failing tests (including Review Focus scope checks)**
  - `scope_test.go` (`TestScopeMiddleware` — *Review Focus*): missing `X-Tenant-ID`, missing `X-Environment`, unknown tenant, or invalid env `"qa"` returns `400`/`404` and does not invoke `next`; valid `(default, prod)` attaches `scope.Scope`.
  - `rbac_test.go`:
    - `TestScopedVsGlobalBindings`: role bound to `(default, dev)` grants permission in `dev` and denies in `prod` (`403`); normal global binding grants global route permissions only; `is_super_admin = true` global binding cascades across any tenant/env.
    - `TestPIIMasking`: `"alice.tan@bank.com"` -> `"a***@bank.com"`, `"+60123456789"` -> `"+60******89"`, `"S1234567A"` -> `"*****567A"`.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/scope/... ./internal/platform/rbac/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `003_rbac.sql`, `scope`, and `rbac`**
  Create `roles` (with `is_super_admin BOOLEAN`), `permissions`, `role_permissions`, and `user_role_bindings` (nullable `tenant_id`, nullable `environment`, with check constraint `(tenant_id IS NULL) = (environment IS NULL)`). Implement middleware and masking helpers.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/scope/... ./internal/platform/rbac/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/003_rbac.sql internal/platform/scope internal/platform/rbac && git commit -m "feat(rbac): add tenant/env scope isolation, RBAC evaluator, and PII masking"`

---

### Task 5: Module Registry & Bootstrap Metadata (`internal/platform/registry`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/registry/registry.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/registry/bootstrap_handler.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/registry/registry_test.go`

**Interfaces:**
- Consumes: `httpkit`, `auth`, `scope`, `rbac`, `db`.
- Produces:
  - `registry.NavItem`, `registry.NavGroup` (fields: `Key`, `Label`, `RequiredPermissions []string`, `Items []NavItem`)
  - `registry.PlatformDeps` (shared dependencies injected into modules: `Pool`, `Audit`, `Approvals`, `Outbox`, `RBAC`, `Auth`, `Scope`)
  - `registry.Module` interface (`Name`, `Permissions`, `Navigation`, `ApprovalActions`, `RegisterRoutes`)
  - `registry.App.Register(m registry.Module) error`
  - `registry.App.Mount(mux *http.ServeMux) error` (validates uniqueness, syncs `permissions` table, mounts module routes and `GET /v1/meta/bootstrap`)

- [ ] **Step 1: Write failing tests**
  Write `registry_test.go`:
  - `TestDuplicatePermissionOrActionRejected`: registering two modules declaring the same permission key or approval action key returns an explicit error on `Register`/`Mount`.
  - `TestBootstrapFiltersNavigationByPermissions`: given an authenticated user holding `customers:read` but not `flags:read`, `GET /v1/meta/bootstrap` returns `customers` nav items and excludes `flags` nav items, alongside available `(tenant, environment)` scopes.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/registry/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `registry.go` and `bootstrap_handler.go`**
  Implement module registration, permission catalog upsert into `permissions`, and `/v1/meta/bootstrap` handler.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/registry/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add internal/platform/registry && git commit -m "feat(registry): add Module contract and permission-filtered bootstrap metadata"`

---

### Task 6: Tamper-Evident Per-Stream Audit Trail (`internal/platform/audit`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/004_audit.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/audit/audit.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/audit/diff.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/audit/handler.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/audit/audit_test.go`

**Interfaces:**
- Consumes: `db`, `httpkit`, `rbac`, `scope`.
- Produces:
  - `audit.StreamKey(tenantID, env string) string` (`"platform:global"` when empty, else `"<tenant>:<env>"`)
  - `audit.Entry` (`StreamKey`, `TenantID`, `Environment`, `ActorID`, `ActorEmail`, `ActorType`, `ApproverIDs`, `RequestID`, `IPAddress`, `UserAgent`, `Action`, `ResourceType`, `ResourceID`, `Reason`, `OldValues`, `NewValues`)
  - `audit.Logger`: `RecordTx(ctx context.Context, tx pgx.Tx, entry audit.Entry) error`
  - `audit.Logger`: `VerifyStream(ctx context.Context, streamKey string) (audit.VerifyResult, error)`
  - `audit.ComputeDiff(oldMap, newMap map[string]any) map[string]any`
  - HTTP handlers: `GET /v1/admin/audit-logs` and `GET /v1/admin/audit-logs/verify`

- [ ] **Step 1: Write failing tests (including Review Focus concurrency & tamper tests)**
  Write `audit_test.go` (`TestAuditConcurrencyAndTamperVerification` — *Review Focus*):
  - Launch 20 concurrent goroutines calling `RecordTx` on the same `stream_key` inside transactions; assert `seq` is contiguous `1..20` with zero duplicates and `VerifyStream` returns `Valid: true`.
  - Verify recursive redaction replaces keys matching `password`, `password_hash`, `token`, `secret`, `api_key` with `"[REDACTED]"` in `old_values`, `new_values`, and `diff`.
  - Execute raw SQL `UPDATE audit_logs SET new_values = '{"hacked":true}' WHERE seq = 10` in test and assert `VerifyStream` returns `Valid: false` pointing to `BrokenSeq: 10`.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/audit/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `004_audit.sql` and `internal/platform/audit`**
  Use `SELECT pg_advisory_xact_lock(hashtext($1))` inside `RecordTx`, fetch `(seq, entry_hash)` of latest row for `stream_key`, canonicalize JSON deterministically (sorted keys) for `SHA-256`, insert `seq + 1`.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/audit/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/004_audit.sql internal/platform/audit && git commit -m "feat(audit): add transactional per-stream hash-chained audit trail"`

---

### Task 7: Maker-Checker Approval Engine & Idempotency (`internal/platform/approvals`, `httpkit` idempotency)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/005_approvals.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/approvals/types.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/approvals/engine.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/approvals/handler.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/httpkit/idempotency.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/approvals/approvals_test.go`

**Interfaces:**
- Consumes: `db`, `audit`, `rbac`, `scope`, `httpkit`.
- Produces:
  - `approvals.ActionDef` (`ActionKey`, `ResourceType`, `Description`)
  - `approvals.ApprovalExecutor` interface: `Execute(ctx context.Context, tx pgx.Tx, req approvals.ExecutionInput) (approvals.ExecutionResult, error)`
  - `approvals.Engine.RegisterExecutor(actionKey string, exec approvals.ApprovalExecutor) error`
  - `approvals.Engine.SubmitOrExecute(ctx context.Context, tx pgx.Tx, cmd approvals.SubmitCommand) (approvals.SubmitOutcome, error)`
  - `approvals.Engine.Decide(ctx context.Context, requestID string, decision approvals.DecisionInput) (approvals.Request, error)`
  - `httpkit.IdempotencyMiddleware(pool *pgxpool.Pool) func(http.Handler) http.Handler`
  - Routes: `GET/POST /v1/admin/approval-rules`, `PATCH /v1/admin/approval-rules/{id}/status` (routed through `SubmitOrExecute` when active rule exists!), `GET /v1/admin/approvals`, `POST /v1/admin/approvals/{id}/decisions`, `POST /v1/admin/approvals/{id}/cancel`

- [ ] **Step 1: Write failing tests (including Review Focus & idempotency tests)**
  Write `approvals_test.go`:
  - `TestSubmitOrExecuteBypassVsPending`: no active rule in `dev` executes immediately (`Executed: true`); active rule in `prod` persists `pending` request (`Executed: false`) and records `approval.requested` audit entry.
  - `TestApprovalGuardsAndOptimisticLock` *(Review Focus)*:
    - Maker calling `Decide` on own request fails (`ErrSelfApprovalForbidden` / `403`).
    - Checker lacking `required_roles` fails (`403`).
    - Expired request (`expires_at < now`) fails (`410`) and transitions status to `expired`.
    - When executor detects `target_version` mismatch (`ErrVersionConflict`), `Decide` returns `409 Conflict` and leaves domain row untouched.
    - When `min_approvers` reached and version matches, executor runs inside same tx and audit entry records `maker_id` and `approver_ids`.
  - `TestIdempotencyMiddleware`: repeating `POST` with identical `Idempotency-Key` and body returns cached response without re-executing; reusing key with different body returns `422`.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/approvals/... ./internal/platform/httpkit/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `005_approvals.sql`, `approvals`, and `idempotency.go`**
  Include DB `CHECK (approver_id <> maker_id)` (or trigger/enforced check + service guard), `SELECT ... FOR UPDATE` inside `Decide`, and `idempotency_keys` table storing `(actor_id, method, path, key, request_hash, status_code, response_body)`.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/approvals/... ./internal/platform/httpkit/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/005_approvals.sql internal/platform/approvals internal/platform/httpkit/idempotency.go && git commit -m "feat(approvals): add maker-checker engine and HTTP idempotency middleware"`

---

### Task 8: Transactional Outbox & In-Process Event Bus (`internal/platform/outbox`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/006_outbox.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/outbox/outbox.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/platform/outbox/worker.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/platform/outbox/outbox_test.go`

**Interfaces:**
- Consumes: `db`, `errgroup`, `pgx`.
- Produces:
  - `outbox.Event` (`ID`, `EventType`, `TenantID`, `Environment`, `Payload`)
  - `outbox.Handler`: `func(ctx context.Context, evt outbox.Event) error`
  - `outbox.EnqueueTx(ctx context.Context, tx pgx.Tx, evt outbox.Event) error` (inserts row + `SELECT pg_notify('outbox_events', ...)`)
  - `outbox.NewWorker(pool *pgxpool.Pool, dsn string, pollInterval time.Duration) *outbox.Worker`
  - `worker.Subscribe(eventType string, h outbox.Handler)`
  - `worker.Run(ctx context.Context) error`

- [ ] **Step 1: Write failing tests**
  Write `outbox_test.go`:
  - `TestOutboxLiveNotifyAndPollFallback`: enqueue event in tx; verify subscriber receives it quickly via `NOTIFY`, AND test inserting a row directly without `NOTIFY` is picked up by the safety-net poll interval and marked `processed_at`.
  - `TestOutboxConcurrentWorkersSkipLocked`: run two workers concurrently processing 20 events; assert each event ID is processed exactly once across both workers.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/platform/outbox/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `006_outbox.sql` and `internal/platform/outbox`**
  Implement `EnqueueTx`, `LISTEN outbox_events` loop using dedicated `pgx.Conn`, `FOR UPDATE SKIP LOCKED` batch claimer, and clean shutdown on `ctx.Done()`.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/platform/outbox/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/006_outbox.sql internal/platform/outbox && git commit -m "feat(outbox): add transactional outbox with LISTEN/NOTIFY and poll fallback"`

---

### Task 9: `iam` Module, `flags` Control Plane, Snapshot Compiler & Seed Bootstrap

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/007_flags.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/iam/module.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/iam/service.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/iam/handler.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/iam/seed.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/module.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/service.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/compiler.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/sse_hub.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/handler_admin.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/handler_sdk.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/modules/iam/iam_test.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/modules/flags/flags_test.go`

**Interfaces:**
- Consumes: `registry`, `auth`, `scope`, `rbac`, `audit`, `approvals`, `outbox`, `pkg/eval`.
- Produces:
  - `iam.NewModule(deps registry.PlatformDeps) *iam.Module`
  - `iam.SeedBootstrap(ctx context.Context, pool *pgxpool.Pool, adminEmail, adminPassword string) error` (seeds `default` tenant, `platform_super_admin`, `maker`/`checker` roles, initial admin user, and active `prod` `approval_rules` for `flags`, `customers`, `approval_rule.*`, `iam.*_prod`)
  - `flags.NewModule(deps registry.PlatformDeps) *flags.Module` (registers `flag.env.toggle`, `flag.env.update_config`, `flag.segment.upsert`, `flag.segment.delete` executors; subscribes `SnapshotCompiler.HandleOutboxEvent` to `outbox.Worker`)
  - SDK endpoints: `GET /v1/sdk/snapshots` (ETag/`304`), `GET /v1/sdk/stream` (SSE), `POST /v1/sdk/evaluate`

- [ ] **Step 1: Write failing tests**
  - `iam_test.go`: `TestProdRoleBindingAndSDKKeyRequireApproval` — granting a `prod` role binding or creating a `prod` SDK API key returns `202 Pending` under seeded `prod` rules; checker approval executes it, audits both actors, and allows the new SDK key to authenticate `/v1/sdk/snapshots`.
  - `flags_test.go`:
    - `TestFlagEndToEndApprovalToSnapshotAndSSE`: create flag + segment in `prod`, update targeting rules (returns `202`), checker approves -> outbox rebuilds `CompiledSnapshot` -> `atomic.Pointer` swaps -> connected SSE client receives `snapshot_updated` event -> `GET /v1/sdk/snapshots` returns new ETag (and `304` on matching `If-None-Match`) -> `POST /v1/sdk/evaluate` returns targeted canary/A-B variant.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/modules/iam/... ./internal/modules/flags/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `007_flags.sql`, `iam`, and `flags`**
  Implement `iam` endpoints + `SeedBootstrap` + governance executors; implement `flags` CRUD, atomic whole-ruleset validation (all referenced `variant_key`s and `segment_id`s must exist in the target `(tenant_id, environment)`, distribution weights sum to `10000`), `SnapshotCompiler` (`atomic.Pointer[eval.Snapshot]` map), `SSEHub` fan-out, and SDK handlers.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/modules/iam/... ./internal/modules/flags/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/007_flags.sql internal/modules/iam internal/modules/flags && git commit -m "feat(modules): add iam governance and flags control plane with SSE snapshots"`

---

### Task 10: Proof-of-Concept `customers` Module (`internal/modules/customers`)

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/migrations/008_customers.sql`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/customers/module.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/customers/service.go`
- Create: `/Users/hunghd/git_clone/go_admin/internal/modules/customers/handler.go`
- Test: `/Users/hunghd/git_clone/go_admin/internal/modules/customers/customers_test.go`

**Interfaces:**
- Consumes: `registry`, `rbac`, `scope`, `audit`, `approvals`, `httpkit`.
- Produces:
  - `customers.NewModule(deps registry.PlatformDeps) *customers.Module` (declares `customers:read`, `customers:write`, `customers:pii:unmask`; registers `customer.freeze`, `customer.unfreeze`, `customer.limit.update` approval executors)

- [ ] **Step 1: Write failing tests (including Review Focus env isolation)**
  Write `customers_test.go`:
  - `TestCustomersEnvironmentIsolation` *(Review Focus)*: seed customer `cust-1` in `dev` and `prod` with same `external_ref`; freeze `cust-1` in `dev` (executes immediately with `200`); assert `prod` `cust-1` remains `active`.
  - `TestCustomerPIIMaskingAndUnmaskAudit`: `GET /v1/admin/customers/{id}` with `customers:read` returns masked `email`, `phone`, `national_id`; `POST /v1/admin/customers/{id}/unmask` without `customers:pii:unmask` returns `403`; with permission and `reason`, returns plaintext and creates `customer.pii.unmasked` audit log.
  - `TestCustomerProdFreezeRequiresMakerChecker`: `POST /v1/admin/customers/{id}/freeze` in `prod` returns `202`; checker approves -> customer becomes `frozen`, `version` increments, audit records maker + approver.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./internal/modules/customers/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `008_customers.sql` and `internal/modules/customers`**
  Implement repository, service, masking presenter, optimistic `version` check in executors, and HTTP handlers with `httpkit` pagination headers.
- [ ] **Step 4: Run tests to verify pass**
  Run: `TEST_DATABASE_URL=... go test -race ./internal/modules/customers/...`
  Expected: PASS.
- [ ] **Step 5: Commit**
  `git add migrations/008_customers.sql internal/modules/customers && git commit -m "feat(customers): add env-isolated neobank customers PoC module"`

---

### Task 11: Public Go SDK (`pkg/flagclient`), `cmd/server` & `cmd/demo-service`

**Files:**
- Create: `/Users/hunghd/git_clone/go_admin/pkg/flagclient/client.go`
- Create: `/Users/hunghd/git_clone/go_admin/pkg/flagclient/sse.go`
- Create: `/Users/hunghd/git_clone/go_admin/cmd/server/main.go`
- Create: `/Users/hunghd/git_clone/go_admin/cmd/demo-service/main.go`
- Create: `/Users/hunghd/git_clone/go_admin/README.md`
- Test: `/Users/hunghd/git_clone/go_admin/pkg/flagclient/client_test.go`

**Interfaces:**
- Consumes: `pkg/eval`, `internal/platform/*`, `internal/modules/*`.
- Produces:
  - `flagclient.New(cfg flagclient.Config) (*flagclient.Client, error)`
  - `(c *Client) Start(ctx context.Context) error`
  - `(c *Client) Close(ctx context.Context) error`
  - `(c *Client) Bool(key string, evalCtx eval.Context, fallback bool) bool`
  - `(c *Client) String(key string, evalCtx eval.Context, fallback string) string`
  - `(c *Client) Number(key string, evalCtx eval.Context, fallback float64) float64`
  - `(c *Client) JSON(key string, evalCtx eval.Context, target any) error`
  - `(c *Client) Evaluate(key string, evalCtx eval.Context) eval.Result`
  - `cmd/server`: supports `serve` and `seed` subcommands with graceful shutdown on `SIGINT`/`SIGTERM`.

- [ ] **Step 1: Write failing tests (including Review Focus SDK outage/reconnect)**
  Write `pkg/flagclient/client_test.go` (`TestFlagClientOutageAndReconnect` — *Review Focus*):
  - Mock server serves initial snapshot v1; `Start(ctx)` loads v1 and `Bool` returns expected variant.
  - Mock server pushes corrupt SSE data line -> client ignores without crashing and keeps v1.
  - Mock server drops SSE connection, advances to snapshot v2, and comes back -> client reconnects via backoff, fetches v2 via ETag, and `Bool` reflects v2.
  - When server stays unreachable after `Start`, `Bool` continues returning cached v2 cleanly.
- [ ] **Step 2: Run tests to verify failure**
  Run: `go test -race ./pkg/flagclient/...`
  Expected: FAIL.
- [ ] **Step 3: Implement `pkg/flagclient`, `cmd/server`, `cmd/demo-service`, and `README.md`**
  Implement `flagclient` (`atomic.Pointer[eval.Snapshot]`, SSE scanner, exponential backoff + jitter, ETag polling fallback), wire all platform services & modules in `cmd/server/main.go` using `errgroup`, add `seed` subcommand, and build `cmd/demo-service` exposing `/check?user_id=...` using `pkg/flagclient`.
- [ ] **Step 4: Run full suite & smoke verify**
  Run: `TEST_DATABASE_URL=... go test -race ./...`
  Expected: All packages PASS with zero race warnings.
- [ ] **Step 5: Commit**
  `git add pkg/flagclient cmd README.md && git commit -m "feat: add pkg/flagclient SDK, server wiring, and demo-service"`

---

## Self-Review Checklist (Completed)

- **Spec coverage:** Every component in `docs/superpowers/specs/2026-11-14-go-admin-control-plane-design.md` maps directly to Tasks 1–11 (`registry`, `auth` + `SDK API keys`, `scope` + `rbac` + PII masking, per-stream `audit`, full-governance `approvals` + `idempotency`, `outbox`, `iam` + `flags` + `SnapshotCompiler`/`SSEHub`, `customers` PoC, `pkg/flagclient`, `cmd/server` + `cmd/demo-service`).
- **Type consistency:** `eval.Snapshot`, `registry.Module`, `audit.RecordTx`, `approvals.SubmitOrExecute`, `outbox.EnqueueTx`, `scope.Scope`, and `rbac.Can` match identically across `Interfaces` blocks.
- **Review Focus:** All 5 edge-case/failure-mode classes are pinned to concrete tests in Tasks 2, 4, 6, 7, 10, and 11.
