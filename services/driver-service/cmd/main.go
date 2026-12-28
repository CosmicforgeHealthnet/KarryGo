// Command cmd is driver-service: the taxi, dispatch and hauling driver modes
// in one process, serving all of their routes from one port.
//
// Settings:
//
//	DRIVER_HTTP_ADDR         combined listener (default :8116)
//	DRIVER_MODES             modes to run, in order (default taxi,dispatch,hauling,driver)
//	DRIVER_LEGACY_LISTENERS  keep old ports open, e.g. taxi=:8102,dispatch=:8103,hauling=:8104
//
// Each mode keeps its own settings (TAXI_*, DISPATCH_*, HAULING_* and the
// names it always read). For local development each mode's own .env file is
// loaded from its folder.
//
// The driver module ("driver") is the driver account: one sign-in across the
// modes. A driver token is accepted on every mode's routes on the combined
// listener; the host swaps it for that mode's own token (internal/driverlink).
//
// The modes can share one database, one schema each. Each mode's database URL
// then names its schema (see .env.example), and startup refuses settings that
// would put two modes in the same schema of the same database.
package main

import (
	"context"
	"log"
	"os"

	"github.com/joho/godotenv"

	dispatchapp "cosmicforge/logistics/services/driver-service/dispatch/app"
	driverapp "cosmicforge/logistics/services/driver-service/driver/app"
	haulingapp "cosmicforge/logistics/services/driver-service/hauling/app"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
	taxiapp "cosmicforge/logistics/services/driver-service/taxi/app"
)

func main() {
	// driver-service's own .env first, then each mode's.
	_ = godotenv.Load()
	for _, m := range []struct{ path, prefix string }{
		{"taxi/.env", "TAXI"},
		{"dispatch/.env", "DISPATCH"},
		{"hauling/.env", "HAULING"},
	} {
		if err := modhost.LoadModeEnv(m.path, m.prefix); err != nil {
			log.Fatalf("driver-service: load %s: %v", m.path, err)
		}
	}

	// The modes' migration files live in their own folders.
	for key, dir := range map[string]string{
		"TAXI_MIGRATIONS_DIR":    "taxi/migrations",
		"HAULING_MIGRATIONS_DIR": "hauling/migrations",
		"DRIVER_MIGRATIONS_DIR":  "driver/migrations",
	} {
		if os.Getenv(key) == "" {
			_ = os.Setenv(key, dir)
		}
	}

	builders := map[string]modhost.Builder{
		"taxi":     taxiapp.Build,
		"dispatch": dispatchapp.Build,
		"hauling":  haulingapp.Build,
		"driver":   driverapp.Build,
	}
	cfg, err := modhost.ConfigFromEnv([]string{"taxi", "dispatch", "hauling", "driver"})
	if err != nil {
		log.Fatalf("driver-service: %v", err)
	}
	// The modes and the driver account find each other through one registry.
	registry := driverlink.New()
	cfg.Context = func(ctx context.Context) context.Context { return driverlink.WithRegistry(ctx, registry) }
	cfg.Translate = registry.Translate
	databaseURLs := map[string]string{}
	for _, mode := range cfg.Modes {
		databaseURLs[mode] = os.Getenv(databaseURLKeys[mode])
	}
	if err := modhost.CheckSharedDatabases(databaseURLs); err != nil {
		log.Fatalf("driver-service: %v", err)
	}
	modhost.Run(cfg, builders)
}

// databaseURLKeys names the setting each mode reads its database URL from.
var databaseURLKeys = map[string]string{
	"taxi":     "TAXI_DATABASE_URL",
	"dispatch": "DISPATCH_DELIVERY_DATABASE_URL",
	"hauling":  "HAULING_DATABASE_URL",
	"driver":   "DRIVER_DATABASE_URL",
}
