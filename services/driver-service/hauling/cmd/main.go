// Command cmd runs the hauling mode on its own, exactly as driver-hauling-service
// did: same settings, same routes, same port. The combined driver-service
// command (services/driver-service/cmd) runs it together with the other
// modes.
package main

import (
	"github.com/joho/godotenv"

	"cosmicforge/logistics/services/driver-service/hauling/app"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
)

func main() {
	_ = godotenv.Load()
	modhost.RunStandalone("hauling", ":8104", app.Build)
}
