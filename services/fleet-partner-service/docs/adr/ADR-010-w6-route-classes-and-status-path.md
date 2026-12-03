# ADR-010 (W6): Route-class base paths and the dependency status path

- Status: PROPOSED (W6, 2026-12-03) - extends ADR-003
- Affected specification: Sections 36 (route classes), 65.1 (status endpoints)

## Context

ADR-003 kept `/fleet-partner/v1` (public) and `/internal/fleet-partner/v1` (internal)
instead of `/api/v1/corporate-logistics` and `/internal/v1/corporate-logistics`. It did
not name the other route classes or the Section 65.1 platform endpoints:

| Spec path | Fleet path |
| --- | --- |
| `/api/v1/corporate-logistics/customer-portal` | `/fleet-partner/public/v1` (quotation secure-link API only) |
| `/api/v1/corporate-logistics/integrations` | `/fleet-partner/integrations/v1` |
| `/internal/v1/status/dependencies` | `/internal/fleet-partner/v1/status/dependencies` |
| `/healthz`, `/readyz`, `/version` | same (root) |

## Decision

Keep the Fleet route-class prefixes and mount the Section 65.1 dependency status route
under the existing internal base path, behind the same HMAC service authentication,
nonce replay protection and rate limiting as every other internal route. `/healthz`,
`/readyz` and `/version` are served at the root exactly as specified, next to the
existing `/health`, `/live` and `/ready`, which stay for current probes.

## Rationale

Each route class has its own authentication middleware chain in `internal/app/app.go`;
a second internal prefix would need a second copy of that chain and a second set of
risk-registry and object-authorization entries. Callers (admin backoffice, analytics)
already address `/internal/fleet-partner/v1`.

## Consequences

- OpenAPI: `docs/openapi/section29-reliability-observability.openapi.json` documents
  the Fleet paths; `internal/section29contract` pins their security posture.
- Rollback: not applicable.
