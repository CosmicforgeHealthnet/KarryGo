# ADR-009 (W6): HMAC-signed platform tokens instead of a JWKS endpoint

- Status: PROPOSED (W6, 2026-12-03)
- Affected specification: Sections 64.1 (JWT validation), 67.3 (identity variables)

## Context

Section 67.3 describes asymmetric JWT validation against an issuer's JWKS
(`JWKS_URL`, key rotation by `kid`, `iss`/`aud`/`nbf` checks). The platform has no
identity provider and no JWKS endpoint: every user-facing service issues and verifies
its own access tokens with `shared/go/auth.TokenSigner`, an HS256 JWT keyed by a
per-service secret (`FLEET_PARTNER_ACCESS_TOKEN_SECRET` for corporate users).
Service-to-service calls use HMAC request signing (`shared/go/serviceauth`, HMAC v2
with timestamp freshness and a durable nonce store), never bearer tokens.

## Decision

Keep HS256 platform tokens and HMAC service signing. Fleet validates on every request:
signature, `typ`, expiry, role and service claims, and (beyond the token) the session's
revocation state and the membership's tenant scope, resolved server-side. W5 owns adding
`iss`/`aud`/`nbf` claims and tests (gap 64.1) within this model.

## Rationale

- The token issuer and verifier are the same service, so a shared secret has no key
  distribution problem; a JWKS endpoint would add an availability dependency without a
  second party to serve.
- Mid-lifetime revocation is enforced by the session-status check on every tenant
  request, which a stateless JWKS-validated token would not give.
- Moving to asymmetric keys is a platform-wide change (customer, taxi, dispatch,
  hauling, wallet share `shared/go/auth`) and belongs in a platform ADR.

## Consequences

- Secret rotation requires a coordinated restart; the session store bounds the blast
  radius of a leaked secret to the token lifetime.
- `JWKS_URL` and related Section 67.3 variables are not read.
- Rollback: not applicable.
