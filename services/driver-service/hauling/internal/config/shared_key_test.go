package config

import (
	"os"
	"testing"
)

func TestSharedKeyPrefersThisModesCopy(t *testing.T) {
	t.Setenv("FLEET_PARTNER_SERVICE_SECRET", "unprefixed")
	os.Unsetenv("HAULING_FLEET_PARTNER_SERVICE_SECRET")
	if got := sharedKey("FLEET_PARTNER_SERVICE_SECRET"); got != "FLEET_PARTNER_SERVICE_SECRET" {
		t.Fatalf("without a HAULING_ copy: %q", got)
	}
	t.Setenv("HAULING_FLEET_PARTNER_SERVICE_SECRET", "mine")
	if got := sharedKey("FLEET_PARTNER_SERVICE_SECRET"); got != "HAULING_FLEET_PARTNER_SERVICE_SECRET" {
		t.Fatalf("with a HAULING_ copy: %q", got)
	}
}
