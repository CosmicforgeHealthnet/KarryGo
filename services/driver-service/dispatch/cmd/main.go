// Command cmd runs the dispatch mode on its own, exactly as
// driver-dispatch-delivery-service did: same settings, same routes, same
// port. The combined driver-service command (services/driver-service/cmd)
// runs it together with the other modes.
package main

import (
	"github.com/joho/godotenv"

	"cosmicforge/logistics/services/driver-service/dispatch/app"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
)

func main() {
	// Best-effort .env load for local development.
	_ = godotenv.Load()
	modhost.RunStandalone("dispatch", ":8103", app.Build)
}
