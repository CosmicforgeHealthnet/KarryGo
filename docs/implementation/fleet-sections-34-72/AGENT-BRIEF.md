# Brief for Sections 34-72 work streams (read fully before coding)

Context: KarryGo monorepo, Go service `services/fleet-partner-service` (the spec calls it
"corporate logistics service"). Spec: KarryGo Corporate Logistics Backend Implementation
Specification v2.0. The open gaps are in `docs/implementation/fleet-sections-34-72/00-gap-register.md`
and `02-events-workers.md`. Earlier decisions: `services/fleet-partner-service/docs/adr/` (ADR-003 keep
`/fleet-partner/v1` base path; ADR-004 Section 63 error catalogue; ADR-005 signed HTTP event transport
with Section 61 names; ADR-002 AI deferred; ADR-006 company approval). Read the repo CLAUDE.md
architecture rules (no cross-service DB access, internal calls via HMAC serviceauth clients, money in
kobo/minor int64, handlers thin, usecases own rules, repositories own SQL, tenant scoping by
organization_id in every query, transactional outbox + audit on every state change).

Rules:
- Backend only. No Flutter / web / Next.js changes.
- Implement real behaviour with tests; never add a variable, route or table that does nothing.
  Where the spec genuinely cannot be met (needs infra or a product decision), write an ADR in
  `services/fleet-partner-service/docs/adr/` (next free number; prefix your file with your stream id
  in the title, e.g. "ADR-0xx (W3): ...") explaining the deviation, and list it in your report.
- Follow existing patterns in neighbouring features (state matrices, `tenantcmd`, `respond`,
  outbox `events` package, `audit` recorder, `riskregistry` route catalogue, `stepup` registry,
  `queryallow` filter registry, section contract tests). New tenant routes MUST be added to
  `internal/platform/riskregistry/registry.go` and any route-catalogue/contract tests that enumerate
  routes, plus `docs/openapi` if the service keeps an OpenAPI file for that area.
- New feature behaviour is behind a config flag only when the spec says so; default per spec 67.9.
  Add config fields at the END of the `Config` struct and of the `Load()` literal in
  `internal/config/config.go`, in a block commented with your stream id, to keep merges simple.
  Also add the variable to `services/fleet-partner-service/.env.example`.
- Migrations: paired `NNNNNN_name.up.sql` / `.down.sql` in `services/fleet-partner-service/migrations`.
  Reserved number ranges (do not use others): W2 000107-000119, W3 000120-000139, W4 000140-000149,
  W5 000150-000159, W6 000160-000164, W7 000165-000174, W8 none in Fleet.
  Keep migrations additive and reversible; existing rows must stay valid (backfill in the migration
  when a new NOT NULL column is added).
- Changes to ANY other service or `shared/go`: allowed only when needed, must be additive and
  backward compatible, with that service's tests run. List every such change in your report under
  "Changes outside fleet-partner-service" (file, what, why, compatibility).
- Tests: real PostgreSQL. Use
  `FLEET_PARTNER_TEST_DATABASE_URL=postgres://postgres@127.0.0.1:55432/fleet_test_<your stream id lowercased>?sslmode=disable`
  (database already exists; cluster on port 55432). NEVER use port 5432. Read
  `services/fleet-partner-service/docs/local-development.md` for how the harness migrates.
  Before finishing run: `gofmt -l` (clean for files you touched), `go vet ./...`, `go build ./...`,
  and `go test -p 1 -count=1 ./...` for fleet-partner-service (report pass/fail counts honestly;
  if a failure is pre-existing, prove it by running the same test on the base commit).
  No C compiler: `-race` is unavailable; say so.
- Commit your work on your worktree branch in logical commits; each message ends with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Do not push. Do not touch `main`.
- Do NOT edit `docs/implementation/fleet-sections-34-72/00-gap-register.md`, `01-change-log.md` or
  `02-events-workers.md`. Instead write `docs/implementation/fleet-sections-34-72/1x-<stream>-report.md`
  (e.g. `12-w2-report.md`) with: rows closed (gap id -> commit, files, test name), rows not closed with
  reason, ADRs written, changes outside Fleet, config variables added, migrations added, test results.
- Final message back: short summary + the report path + branch name + list of commits.
