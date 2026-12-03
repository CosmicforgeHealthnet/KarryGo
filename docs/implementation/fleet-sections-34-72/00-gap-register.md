# Fleet Sections 34-72: gap register

Re-audited 2026-12-03 against `staging` HEAD (`f252cd4a`), Fleet migrations through
`000106`. Method: every row the 2026-11-13 audit (`docs/implementation/spec-v2-audit/`)
marked PARTIAL or MISSING in Sections 34-72 was re-checked against code. Rows closed
since then are not repeated here. Part 2 detail Sections 37-56 were folded into the
Sections 5-20 and 21-33 rounds; only their residual gaps appear below.

Owner column: the work stream that closes the row (W1-W6, see bottom). Status values
are updated in `01-change-log.md` as rows close.

## Section 57 - schema

| Row | Gap | Owner |
|---|---|---|
| 57.2 provider_branch_assignments | Only `home_branch_id`; no primary/secondary branch history; no `POST /providers/{id}/branches` | W3 |
| 57.2 provider_availability_projections | Recomputed on read (deliberate). Needs ADR or table | W3 |
| 57.2 provider_decline_events | Split over three tables; no single append-only table with `safety_related` | W3 |
| 57.5 route_assignments | No route-plan-level assignment row with a response deadline | W3 |
| 57.5 work_order_tasks | Missing | W3 |
| 57.5 inventory_locations / inventory_balances | Missing (parts use a projection column) | W3 |
| 57.6 inventory_lots | Only lot_reference text; no lot table with dates | W3 |
| 57.6 receivable_ledger_entries | Mutable row per invoice, not an append-only subledger | W3 |
| 57.6 payroll_entries | No per-membership gross/deduction/net rows | W3 |
| 57.6 provider_statements | Computed on demand; no stored statement | W3 |
| 57.6 budget_lines | Folded into budgets; cost_centre free text, no FK | W3 |
| 57.6 cost_allocations | source_type limited to EXPENSE | W3 |
| 57.7 wallet projections | No single balance row (available/pending/last_event_id) | W3 |
| 57.7 idempotency_records | response_body stored unencrypted; no resource_type/id | W5 |
| 57.7 dead_letter_messages | No generic DLQ table with resolution note | W3 |
| 57.8 runtime role | No least-privilege role; append-only tables not GRANT-restricted | W3 |
| 57.0 IDs/archived_at | Prefixed text IDs and partial archived_at (deliberate): ADR needed | W6 |

## Section 58 / Appendix B - state machines

| Row | Gap | Owner |
|---|---|---|
| 58 preamble | Offer SetStatus has no from-state guard; cancelOpenWork writes no audit/outbox; assets and work orders use raw status SQL | W2 |
| 58.1 Organization | No REJECTED/RESTRICTED/CLOSURE_PENDING; closure sets CLOSED without RequireTransition; closure checkers all UNKNOWN (closure always blocked) | W2 |
| 58.2 Membership | No TEMPORARILY_UNAVAILABLE; membership EXPIRED never applied; ENDING->REMOVED has no worker; activation lacks compliance/service-role gate; no `POST /providers/{id}/activate` | W2 |
| 58.3 Offer | RESERVED offers never expire; source expiry maps to CANCELLED not EXPIRED; delegated accept marks ACCEPTED before source confirmation | W2 |
| 58.5 Order | No SUBMITTED/REJECTED/READY_FOR_DISPATCH/EXECUTION_REQUESTED/IN_EXECUTION; no `POST /orders/{id}/request-execution` | W2 |
| 58.6 Shipment | Missing LOADED, AT_HUB, OUT_FOR_DELIVERY, DELIVERED, DELIVERY_FAILED, RETURNING, RETURNED, EXCEPTION transitions | W2 |
| 58.7 Asset | CHECK lacks DRAFT/PENDING_VERIFICATION/RESTRICTED/RESERVED/INSPECTION_DUE/MAINTENANCE_HOLD; no matrix; raw UPDATEs; retired asset can be BLOCKED (bug); retirement without approval; no `POST /assets/{id}/reserve` | W2 |
| 58.8 Work order | Missing SCHEDULED/WAITING_PARTS/QUALITY_CHECK/RETURNED_TO_SERVICE; approve from DRAFT; no cost threshold or self-approval guard | W2 |
| 58.9 Invoice | Approve from DRAFT; no self-approval guard; cancel of ISSUED/OVERDUE without approval or reversal; OVERDUE never set on invoices; no REJECTED; no status history | W2 |
| 58.10 Receipt | No state history; legacy direct-stock receipt route bypasses the aggregate | W2 |
| App B inspection result | FAIL/CRITICAL_FAIL vs FAIL_NONCRITICAL/FAIL_CRITICAL | W2 |

## Section 59 - API catalogue (9 of 88 earlier gaps still open)

| Route | Gap | Owner |
|---|---|---|
| POST /providers/{id}/activate | Missing | W2 |
| POST /providers/{id}/branches | Read-only today | W3 |
| GET /provider-performance | Only per-provider view; no org list with filters | W4 |
| POST /contracts/{id}/amendments | Missing | W4 |
| POST /orders/{id}/request-execution | Missing | W2 |
| POST /assets/{id}/reserve | Missing | W2 |
| POST /inspections/{id}/items | Items only accepted at completion | W4 |
| POST /inventory-items | No item master | W4 |
| POST /allocations/{id}/cancel | Requester cannot cancel | W4 |

## Sections 60-62 - contracts, events, workers

See `02-events-workers.md` (filled from the Section 60-62 re-audit). Owner W1.

## Section 63 - errors

43 of 58 codes never returned; generic shared codes used instead. Owner W1.

## Section 56 / 64 - security, privacy, audit

| Row | Gap | Owner |
|---|---|---|
| 56 privacy requests | Completion stores an operator report; no export/erasure execution; no erasure worker | W5 |
| 56 /security-events | Auth events only, capped 500, no paging | W5 |
| 56.4 events | retention_action.completed/failed not emitted | W5 |
| 56 provider departure | No data minimisation on membership end | W5 |
| 56 session_risk_records | Missing (was "deliberately not built"); spec requires | W5 |
| 64.4 KMS/envelope encryption | fieldcrypto unused; no key id | W5 |
| 64.6 audit minimums | No outcome / ip_hash / ua_hash; denied attempts audited only for documents and approvals; no permission before/after hashes; assignment response lacks device/session | W5 |
| 64.3 visibility | Internal provider payout policy switch; HR medical/safety tier; audit export dataset | W5 |
| 64.1 JWT | No iss/aud/nbf validation tests | W5 |
| 64.5 retention | Retention ignores disputes/claims/tax periods | W5 |

## Section 65 - observability

| Row | Gap | Owner |
|---|---|---|
| 65.1 | /healthz, /readyz (degraded state), /version, /internal/v1/status/dependencies | W6 |
| 65.2 | No SLO document; histograms have no buckets (P95 unmeasurable) | W6 |
| 65.3 | Missing metric families: DB query duration, outbox family label, inbox lag/gap, job type label, assignment response latency, wallet reconciliation, projection freshness, security denials, imports/reports, compliance backlog, runtime collector; no alert rules | W6 |
| 65.4 | Logs lack resource type/id; no DB span; no trace exporter | W6 |
| 65.5 | 5 runbooks missing, 7 partial | W6 |

## Section 67 / 68 - environment and rollout

| Row | Gap | Owner |
|---|---|---|
| 67 | 40 variables absent; PRICING_ENGINE_MODE and PROVIDER_COMMERCIAL_FIELDS_ENABLED absent (no startup rejection) | W1 |
| 67.7 | Wallet allocation kill switch defaults false (spec: true) | W1 |
| 67.9 | FEATURE_* gates under other names; FEATURE_PROVIDER_SPONSORED_ACCOUNTS has no gate | W1 |
| 68 | Marketplace writes hard-coded on; no per-organization allowlist; onboarding/provisioning have no rollout flag | W1 |
| 68 / 72 | Deviations without ADRs (env naming, IDs, availability projection, JWT model) | W6 |

## Section 71 checklist residue

71.2.3 runtime role (W3), 71.5.2 alerts (W6), 71.5.4 runbooks (W6), 71.6.1 JWT tests (W5),
71.6.4 encryption (W5), 71.6.5 privacy execution (W5), 71.8.2 `-race`/secret scan/full gofmt
in CI (W6), 71.8.4 flags (W1), 71.8.5 ADRs (W6). Not closable in code: 71.5.5 PITR,
71.8.3 performance evidence on production-like load, R12 GA evidence.

## Work streams

- W1 errors, config/env, rollout flags, events and workers (coordinator)
- W2 state machines and lifecycle routes
- W3 schema catalogue and provider branches
- W4 remaining Section 59 routes
- W5 security, privacy, audit
- W6 observability, runbooks, ADRs, CI gates
