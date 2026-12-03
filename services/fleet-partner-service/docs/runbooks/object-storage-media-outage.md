# Runbook: object storage / media-file-service outage

Fleet stores document metadata; files live in media-file-service (backed by object storage).

## Signals

- `fleet_partner_media_authority_failures_total`, `fleet_partner_document_worker_failures_total`,
  `fleet_partner_document_reconciliation_failures_total`.
- `fleet_partner_circuit_breaker_state{dependency="media-file-service"}`, dependency status
  `GET /internal/fleet-partner/v1/status/dependencies`, `/readyz` degraded with
  `dependency:media-file-service`.
- With retention execution on (`FLEET_PARTNER_RETENTION_EXECUTION_ENABLED`), `/ready` reports
  `retention_expired_export` when the media client is not configured.

## Contain

- Uploads and downloads fail cleanly (dependency unavailable) - no partial document rows are
  committed as verified. To stop users retrying into an outage, disable writes/downloads
  temporarily: `FLEET_DOCUMENTS_WRITES_ENABLED=false`, `FLEET_DOCUMENTS_DOWNLOAD_ENABLED=false`
  (or `FLEET_DOCUMENTS_KILL_SWITCH=true`).
- Pause the deletion worker during the outage so deletions are not marked failed repeatedly:
  `FLEET_DOCUMENTS_DELETION_WORKER_ENABLED=false`.

## Recover

1. Wait for media-file-service health; the circuit half-opens and closes on success.
2. Re-enable flags.
3. Replay: `POST /fleet-partner/v1/documents/reconciliation-cases/:caseId/replay`,
   `POST /fleet-partner/v1/documents/deletion-requests/:requestId/replay`,
   exports `POST /fleet-partner/v1/exports/:exportId/replay`.

## Verify

Media failure counters flat, reconciliation cases drained
(`GET /fleet-partner/v1/documents/reconciliation-cases`).
