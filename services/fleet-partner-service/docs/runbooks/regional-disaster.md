# Runbook: regional disaster (loss of the primary region or database)

Reference: `docs/section29-disaster-recovery.md` (RPO/RTO, backup/restore evidence),
`scripts/backup.sh`, `scripts/restore-verify.sh`.

## Honest limits

RPO is bounded by backup cadence unless the hosting platform's managed PostgreSQL PITR is
enabled (Section 71.5.5 is not closable in code). Event transport state in Redis is not the
source of truth: the transactional outbox in PostgreSQL is, so a restored database republishes
every `PENDING` event.

## Procedure

1. Declare the incident; stop writes in the failed region (scale API and worker to zero) so two
   primaries never accept writes.
2. Restore the Fleet database in the recovery region from the latest backup / PITR point
   (`scripts/restore-verify.sh` documents the verification steps). Never point Fleet at another
   service's database.
3. Deploy the same image (`GET /version` commit) with the recovery region's
   `FLEET_PARTNER_DATABASE_URL`, Redis and downstream `FLEET_PARTNER_*_BASE_URL` values.
4. Start one API replica with `FLEET_PARTNER_WORKER_ENABLED=false`; confirm `/readyz` (database,
   migrations, audit persistence critical checks) before enabling workers.
5. Enable workers. The outbox republishes pending events; consumers dedupe through their inboxes,
   so duplicates are safe.
6. Reconcile with the authorities, which may hold newer truth than the restored point:
   finance read-back (`wallet-discrepancy.md`), execution read-back
   (`source-execution-unknown.md`), synchronization reconciliation
   (`event-consumer-lag-or-gap.md`).

## Verify

`fleet_partner_wallet_reconciliation` clean, no open gaps, backlogs drained, `GET /version`
`schemaVersion` matches the restored schema.
