package main

import (
	"context"
	"testing"
)

// The live rider count runs against the real schema in CI.
func TestRiderSupplyQueryRuns(t *testing.T) {
	pool := contractTestPool(t)
	free, busy, err := section17CVendorDelivery{db: pool}.RiderSupply(context.Background(), "biz_missing", "br_missing")
	if err != nil {
		t.Fatalf("rider supply: %v", err)
	}
	if free != 0 || busy != 0 {
		t.Fatalf("unknown branch has riders: %d free, %d busy", free, busy)
	}
}
