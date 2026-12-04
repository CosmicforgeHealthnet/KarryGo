# Runbook: wallet discrepancy (Fleet projection vs payment-wallet-service)

payment-wallet-service is the money authority. Fleet holds read projections and sends
instructions; it never corrects a balance locally.

## Signals

- `FleetWalletDivergenceUnresolved` (critical):
  `fleet_partner_wallet_reconciliation{status=~"UNKNOWN|DEAD_LETTER"}` or
  `{freshness="GAP_DETECTED"}`, labelled by `currency`.
- `fleet_partner_projection_oldest_stale_age_seconds{projection_type=~"finance_.*|wallet_transaction"}`.
- `/readyz` degraded with `dependency:payment-wallet-service` (wallet circuit open).

## First steps

1. Freeze new money movement if instructions are being sent against a diverged projection:
   `FLEET_FINANCE_EXECUTION_KILL_SWITCH=true` and/or `FLEET_COMPANY_WALLET_KILL_SWITCH=true`.
   Reads keep working; queued operations stay durable.
2. Check wallet reachability: `GET /internal/fleet-partner/v1/status/dependencies`.

## Reconcile

- List: `GET /fleet-partner/v1/finance/reconciliation-cases` (permission
  `finance.reconciliation.read`).
- Ask the authority: `POST /fleet-partner/v1/finance/reconciliation-cases/:projectionId/read-back`
  (`finance.reconciliation.manage`). Read-back replaces the projection with the authority's
  value at its source version.
- Replay a stuck case: `POST /fleet-partner/v1/finance/reconciliation-cases/:projectionId/replay`,
  operations: `POST /fleet-partner/v1/finance/operations/:operationId/replay` (internal:
  `/internal/fleet-partner/v1/finance/projections/:id/replay`, `/finance/operations/:id/replay`).
- Provider sub-wallet: `.../sub-wallet/allocations/:allocationId/replay`,
  `.../sub-wallet/withdrawals/:withdrawalId/replay`.

`OUTCOME_UNKNOWN` operations are resolved only by read-back, never by resubmitting a new
instruction.

## Verify and close

All `fleet_partner_wallet_reconciliation` series back to `status="IDLE"`, `freshness="CURRENT"`;
lift the kill switches; record the incident and amounts (minor units) in the finance log.
