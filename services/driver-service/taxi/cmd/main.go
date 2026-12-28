// Command cmd runs the taxi mode on its own, exactly as driver-taxi-service
// did: same settings, same routes, same port. The combined driver-service
// command (services/driver-service/cmd) runs it together with the other
// modes.
package main

import (
	"github.com/joho/godotenv"

	"cosmicforge/logistics/services/driver-service/internal/modhost"
	"cosmicforge/logistics/services/driver-service/taxi/app"
)

func main() {
	_ = godotenv.Load()
	modhost.RunStandalone("taxi", ":8102", app.Build)
}
