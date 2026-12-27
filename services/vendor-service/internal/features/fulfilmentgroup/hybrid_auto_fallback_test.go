package fulfilmentgroup

import (
	"context"
	"testing"
	"time"
)

func TestAutoFallbackRefRoundTrip(t *testing.T) {
	ref := autoFallbackRef("cvm_abc:def", 7)
	missionID, version, ok := parseAutoFallbackRef(ref)
	if !ok || missionID != "cvm_abc:def" || version != 7 {
		t.Fatalf("round trip: got %q %d %v", missionID, version, ok)
	}
	for _, bad := range []string{"", "manual-ref", "auto-fallback:", "auto-fallback:cvm_1", "auto-fallback:cvm_1:0", "auto-fallback::3"} {
		if _, _, ok := parseAutoFallbackRef(bad); ok {
			t.Errorf("%q parsed as an automatic handover", bad)
		}
	}
}

// The candidate query runs against the real schema in CI.
func TestAutoFallbackCandidatesQueryRuns(t *testing.T) {
	store := NewStore(integrationPool(t), nil)
	if _, err := store.AutoFallbackCandidates(context.Background(), time.Now().UTC(), 5); err != nil {
		t.Fatalf("candidate query: %v", err)
	}
	if err := store.TouchRiderPresence(context.Background(), "biz_missing", "staff_missing", time.Now().UTC()); err != nil {
		t.Fatalf("presence update: %v", err)
	}
}
