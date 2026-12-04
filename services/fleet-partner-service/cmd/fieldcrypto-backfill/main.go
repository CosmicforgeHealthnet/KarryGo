// Command fieldcrypto-backfill seals every field-encrypted column (spec
// 64.4): legacy plaintext rows, legacy single-key webhook secrets, and
// values sealed under a key id other than FIELD_ENCRYPTION_KEY_ID. It is
// idempotent and safe to re-run; concurrent writers always win (a row is
// rewritten only if it still holds the value that was read).
package main

import (
	"context"
	"fmt"
	"os"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
)

func main() {
	cfg, err := config.Load()
	if err != nil {
		fmt.Fprintf(os.Stderr, "configuration: %v\n", err)
		os.Exit(2)
	}
	envelope, err := fieldcrypto.Configure(cfg.FieldEncryptionKeyID, cfg.FieldEncryptionKeys)
	if err != nil || envelope == nil {
		fmt.Fprintln(os.Stderr, "FIELD_ENCRYPTION_KEY_ID and FIELD_ENCRYPTION_KEYS must be configured")
		os.Exit(2)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Hour)
	defer cancel()
	pool, err := database.NewPool(ctx, cfg.DatabaseURL, database.PoolOptions{})
	if err != nil {
		fmt.Fprintf(os.Stderr, "connect: %v\n", err)
		os.Exit(1)
	}
	defer pool.Close()
	fieldcrypto.SetBlindIndexKey(cfg.BlindIndexKey())
	results, err := app.RunFieldEncryptionBackfill(ctx, pool, envelope, cfg, 200)
	for target, r := range results {
		fmt.Printf("%s: scanned=%d sealed=%d skipped=%d\n", target, r.Scanned, r.Sealed, r.Skipped)
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "backfill: %v\n", err)
		os.Exit(1)
	}
}
