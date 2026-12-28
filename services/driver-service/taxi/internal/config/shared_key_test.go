package config

import (
	"os"
	"testing"
)

func TestSharedKeyPrefersThisModesCopy(t *testing.T) {
	t.Setenv("FLEET_PARTNER_SERVICE_SECRET", "unprefixed")
	os.Unsetenv("TAXI_FLEET_PARTNER_SERVICE_SECRET")
	if got := sharedKey("FLEET_PARTNER_SERVICE_SECRET"); got != "FLEET_PARTNER_SERVICE_SECRET" {
		t.Fatalf("without a TAXI_ copy: %q", got)
	}
	t.Setenv("TAXI_FLEET_PARTNER_SERVICE_SECRET", "mine")
	if got := sharedKey("FLEET_PARTNER_SERVICE_SECRET"); got != "TAXI_FLEET_PARTNER_SERVICE_SECRET" {
		t.Fatalf("with a TAXI_ copy: %q", got)
	}
}
