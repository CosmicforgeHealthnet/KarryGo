# Runbook: compromised organization user or API key

## Signals

- `FleetSecurityDenialAnomaly`: `fleet_partner_security_denials_total` >3x baseline, split by
  `reason_family` (`authentication`, `session`, `step_up`, `authorization`, `rate_limited`) and
  `route_class` (`corporate`, `integration`, `internal`, `public_auth`).
- Organization report of unexpected actions; unusual sessions in `GET /fleet-partner/v1/security/sessions`.

## Organization user

1. Revoke sessions: `POST /fleet-partner/v1/security/sessions/:sessionId/revoke` (all sessions of
   the user), then suspend: `POST /fleet-partner/v1/staff/:staffId/suspend`. Revocation is checked
   on every tenant request, so it takes effect immediately.
2. Review what the user did: request logs by `actorId`; audit records; high-risk actions require
   step-up, so confirm whether step-up grants were used (`GET /fleet-partner/v1/security-events`).
3. Re-enable only after the user re-verifies: `POST /fleet-partner/v1/staff/:staffId/reactivate`.

## Organization API client

1. Revoke: `POST /fleet-partner/v1/integrations/api-clients/:id/revoke`; issue a replacement with
   `POST /fleet-partner/v1/integrations/api-clients` or `.../:id/rotate`.
2. Webhooks signed with a leaked secret: `POST /fleet-partner/v1/integrations/webhooks/:id/rotate-secret`.
3. Review deliveries: `GET /fleet-partner/v1/integrations/webhooks/:id/deliveries`.

## Money and work

If the actor could approve payouts or allocations, freeze money movement
(`FLEET_COMPANY_WALLET_KILL_SWITCH=true`) and follow `wallet-discrepancy.md` to confirm no
instruction was executed without authority.

## Close

Document scope, notify the organization, keep a legal hold if evidence must be preserved
(`POST /fleet-partner/v1/legal-holds`).
