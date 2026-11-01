// Command commerce-settlement-redrive re-queues completed commerce (food/shop)
// trips whose Wallet settlement dead-lettered, so the running service's
// settlement reconciler settles them again through the normal path.
//
// Commerce deliveries used to dead-letter because the Wallet allocation's
// delivery executor was never recorded, which keeps the direct rider payout
// closed. The reconciler now records the executor before releasing, so a
// re-queued trip settles exactly as a fresh one does. Nothing here moves money
// or edits a balance: it only resets the retry state the reconciler reads.
// The release itself is idempotent (deterministic key per booking and vendor
// order), so re-running this, or re-queueing an already-settled trip, cannot
// pay anyone twice.
//
//	cd services/driver-dispatch-delivery-service && go run ./cmd/commerce-settlement-redrive [-dry-run]
package main

import (
	"context"
	"flag"
	"log"

	"github.com/joho/godotenv"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/config"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/database"
)

func main() {
	dryRun := flag.Bool("dry-run", false, "list the trips that would be re-queued without changing them")
	flag.Parse()
	_ = godotenv.Load()
	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	ctx := context.Background()
	db, err := database.NewPool(ctx, cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("connect: %v", err)
	}
	defer db.Close()

	const scope = `t.status='completed' AND t.wallet_settlement_state='DEAD_LETTER'
		AND EXISTS (SELECT 1 FROM commerce_missions m WHERE m.booking_id=t.booking_id AND m.status='accepted')`
	query := `SELECT t.id::text, t.booking_id::text FROM trips t WHERE ` + scope
	if !*dryRun {
		query = `UPDATE trips t SET wallet_settlement_state='PENDING', wallet_settlement_attempts=0,
			wallet_settlement_next_at=now(), wallet_settlement_error_code='',
			wallet_settlement_lease_owner=NULL, wallet_settlement_lease_expires_at=NULL, updated_at=now()
			WHERE ` + scope + ` RETURNING t.id::text, t.booking_id::text`
	}
	rows, err := db.Query(ctx, query)
	if err != nil {
		log.Fatalf("re-queue: %v", err)
	}
	defer rows.Close()
	count := 0
	for rows.Next() {
		var tripID, bookingID string
		if err = rows.Scan(&tripID, &bookingID); err != nil {
			log.Fatalf("scan: %v", err)
		}
		count++
		log.Printf("trip_id=%s booking_id=%s", tripID, bookingID)
	}
	if err = rows.Err(); err != nil {
		log.Fatalf("re-queue: %v", err)
	}
	if *dryRun {
		log.Printf("%d dead-lettered commerce settlement(s) would be re-queued", count)
		return
	}
	log.Printf("re-queued %d commerce settlement(s); the running service settles them on its next reconciler tick", count)
}
