package usecases_test

import (
	"testing"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/usecases"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// payment-wallet keys a mode account by the provider_type it settles under;
// a link event naming anything else would leave that mode's money behind.
func TestWalletProviderTypeMatchesSettlement(t *testing.T) {
	for line, want := range map[driverlink.Line]string{
		driverlink.Taxi:     "taxi",
		driverlink.Dispatch: "dispatch",
		driverlink.Hauling:  "truck_provider",
	} {
		if got := usecases.WalletProviderType(line); got != want {
			t.Errorf("%s: got %q, want %q", line, got, want)
		}
	}
}
