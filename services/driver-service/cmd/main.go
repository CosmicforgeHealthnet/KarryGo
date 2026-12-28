// Command cmd is driver-service: the taxi, dispatch and hauling driver modes
// in one process, serving all of their routes from one port.
//
// Settings:
//
//	DRIVER_HTTP_ADDR         combined listener (default :8116)
//	DRIVER_MODES             modes to run, in order (default taxi,dispatch,hauling)
//	DRIVER_LEGACY_LISTENERS  keep old ports open, e.g. taxi=:8102,dispatch=:8103,hauling=:8104
//
// Each mode keeps its own settings (TAXI_*, DISPATCH_*, HAULING_* and the
// names it always read). For local development each mode's own .env file is
// loaded from its folder.
//
// The modes can share one database, one schema each. Each mode's database URL
// then names its schema (see .env.example), and startup refuses settings that
// would put two modes in the same schema of the same database.
package main

import (
	"log"
	"os"

	"github.com/joho/godotenv"

	dispatchapp "cosmicforge/logistics/services/driver-service/dispatch/app"
	haulingapp "cosmicforge/logistics/services/driver-service/hauling/app"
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
	} {
		if os.Getenv(key) == "" {
			_ = os.Setenv(key, dir)
		}
	}

	builders := map[string]modhost.Builder{
		"taxi":     taxiapp.Build,
		"dispatch": dispatchapp.Build,
		"hauling":  haulingapp.Build,
	}
	cfg, err := modhost.ConfigFromEnv([]string{"taxi", "dispatch", "hauling"})
	if err != nil {
		log.Fatalf("driver-service: %v", err)
	}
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
}
