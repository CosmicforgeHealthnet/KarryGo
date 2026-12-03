# Fleet Sections 34-72: change log

Every closed gap from `00-gap-register.md` / `02-events-workers.md`, with its commit. Work
streams W2-W8 report in `12-w2-report.md` ... `18-w8-report.md`; their rows are copied here as
their branches are merged into `staging`.

## W1 - errors, environment, rollout (coordinator)

| Gap | Change | Commit | Proof |
|---|---|---|---|
| 63 error catalogue | `internal/platform/errorcodes/section63.go`: all 58 Section 63 codes with their HTTP status, Appendix C codes only where Section 63 has none, an alias table for the service's domain codes and a status fallback, so every error response carries a catalogue code. The specific code moves to `error.reason`. `respond` applies it behind `FLEET_PARTNER_SECTION63_ERROR_CODES` (default on). | `13231679` | `TestSection63CatalogueIsComplete`, `TestAliasTargetsAreInCatalogue`, `TestCanonicalMapping`, `TestSection63OnCarriesCatalogueCodeAndReason`, `TestSection63OffKeepsDomainCodes` |
| 67 environment contract | Every Section 67 name accepted as an alias of the existing setting (spec name wins); `PROVIDER_COMMERCIAL_FIELDS_ENABLED=true` and an unknown `PRICING_ENGINE_MODE` refuse startup; fixed `SERVICE_NAME`/`PUBLIC_BASE_PATH`/`INTERNAL_BASE_PATH` asserted; `LOG_REDACTION_ENABLED` must be true in production; production requires the wallet, notification, media and verification base URLs. | `13231679` | `TestSection67DefaultsFollowSpec`, `TestProviderCommercialFieldsMustBeFalse`, `TestSection67RejectsBadValues`, `TestSpecAliasesFeedLegacyNames`, `TestProductionRequiresMandatoryClients` |
| 67.2 DB_STATEMENT_TIMEOUT / DB_MIGRATION_LOCK_ID | Statement timeout on the runtime pool (lifted with `SET LOCAL` inside each migration); migrations run under a PostgreSQL advisory lock. | `13231679` | app and migration suites |
| 67.6 assignment values | `ASSIGNMENT_RESPONSE_TTL` (default 120s, spec) drives the marketplace response window; `PROVIDER_DECLINE_NOTE_MAX_LENGTH` drives decline-note validation. | `13231679` | marketplace suites |
| 67.7 wallet kill switch | `WALLET_ALLOCATION_KILL_SWITCH` / `FLEET_COMPANY_WALLET_KILL_SWITCH` default true. | `13231679` | config suite |
| 67.9 FEATURE_* | `FEATURE_CORPORATE_MARKETPLACE`, `FEATURE_PROVIDER_SPONSORED_ACCOUNTS` (new gates, default false); `FEATURE_PROVIDER_SUBWALLETS`, `FEATURE_PRIVATE_OPERATIONS`, `FEATURE_WAREHOUSE` aliases of the existing module switches. | `13231679` | config suite |
| 68 rollout | Marketplace writes no longer hard-coded on; per-organization allowlist (`FLEET_MARKETPLACE_ORGANIZATION_ALLOWLIST`, R5); provisioning gate (R3); onboarding pilot gate and allowlist (R2). Gates never block a response to an assignment already presented, nor Decline (68.4). | `13231679` | `TestRolloutAllowlists`, marketplace/provider/organization suites |

Staging: `deploy/platform/fleet-staging-modules.txt` switches the marketplace and sponsored accounts
on explicitly and keeps Section 63 codes off until the web app keys on them.

## Changes outside fleet-partner-service

Every change to another service, `shared/go` or deployment files, by stream.

| Stream | Service / path | Change | Why | Compatibility |
|---|---|---|---|---|
| W1 | `deploy/platform/fleet-staging-modules.txt` | Three explicit staging flags | New code defaults would otherwise change staging behaviour | Staging behaviour unchanged |

## Handoffs (not backend; recorded for the owners)

- Fleet web app: switch error handling to Section 63 codes (`authentication_required`,
  `validation_error`, `rate_limit_exceeded`, `downstream_unavailable`, `mfa_required`,
  `invalid_token`, ...); read `error.reason` for the specific case. Then set
  `FLEET_PARTNER_SECTION63_ERROR_CODES=true` on staging.
