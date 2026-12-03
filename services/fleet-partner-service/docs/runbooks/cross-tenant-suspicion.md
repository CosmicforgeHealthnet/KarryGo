# Runbook: cross-tenant access suspicion

Treat as a security incident until disproven. Every tenant query is scoped by
`organization_id`, routes resolve tenant scope server-side and never trust a client-supplied
organization id, and object routes are covered by the object-authorization registry - so a real
cross-tenant read is a severe defect.

## Signals

- `FleetTenantScopeOrReplayDenials`: `fleet_partner_security_denials_total{reason_family=~"tenant_scope|replay|service_scope"}`.
- `FleetInboxPayloadMismatch`: same event id, different payload
  (`fleet_partner_inbox_deliveries_total{result="payload_mismatch"}`).
- A customer report that they can see another organization's data.

## Contain

1. Identify the actor from request logs: `actorType`, `actorId`, `organizationId`,
   `resourceType`, `resourceId`, `route`, `requestId`, `traceId` (logs never carry tokens).
2. Revoke the actor's sessions: `POST /fleet-partner/v1/security/sessions/:sessionId/revoke`
   (organization admin) or suspend the staff member `POST /fleet-partner/v1/staff/:staffId/suspend`;
   for an integration credential `POST /fleet-partner/v1/integrations/api-clients/:id/revoke`.
3. For a service credential, rotate the HMAC secret in `FLEET_PARTNER_SERVICE_SECRETS`
   (versioned credentials when `ServiceCredentialScopingEnabled`).

## Investigate

- Security events: `GET /fleet-partner/v1/security-events`; audit trail of the resource
  (`.../history` and audit routes on the affected object).
- Reproduce against the route with two organizations; check the route has entries in
  `internal/platform/riskregistry` and `internal/platform/objectauth`
  (`TestObjectAuthorizationRegistry_CoversEveryMountedObjectRoute`).
- If data crossed tenants, place a legal hold before any cleanup:
  `POST /fleet-partner/v1/legal-holds`.

## Close

Fix, add a regression test to the IDOR suites (`internal/integration/idor_*_test.go`), notify
affected organizations per the privacy policy.
