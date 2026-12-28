package securehandover

import (
	"testing"
	"time"
)

// The receiver's delivery code lasts the whole delivery; the rider's pickup
// code stays short-lived.
func TestDeliveryCodeOutlivesPickupCode(t *testing.T) {
	p := Policy{}.normalized()
	if got := p.ttl(StageDelivery); got != 6*time.Hour {
		t.Fatalf("delivery code TTL = %v, want 6h", got)
	}
	if got := p.ttl(StagePickup); got != 15*time.Minute {
		t.Fatalf("pickup code TTL = %v, want 15m", got)
	}
	custom := Policy{TTL: time.Minute, DeliveryTTL: 2 * time.Hour}.normalized()
	if custom.ttl(StageDelivery) != 2*time.Hour || custom.ttl(StagePickup) != time.Minute {
		t.Fatal("configured TTLs are not used per stage")
	}
}
