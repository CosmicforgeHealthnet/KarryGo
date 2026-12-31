package adminowner

import (
	"testing"

	"cosmicforge/logistics/shared/go/adminread"
)

func TestTimestampDimensionsStayOpaque(t *testing.T) {
	for in, want := range map[string]string{
		"2027-12-31T00:00:00+00:00":        "2027-12-31T00:00:00Z",
		"2026-12-31T10:45:21.874684+01:00": "2026-12-31T09:45:21.874684Z",
	} {
		got := utcTimestamp(&in)
		if got == nil || *got != want || !adminread.Opaque(*got) {
			t.Fatalf("%s = %v, want %s", in, got, want)
		}
	}
	for _, keep := range []string{"VERIFIED", "NOT_EVALUATED", "true"} {
		if got := utcTimestamp(&keep); *got != keep {
			t.Fatalf("%s changed to %s", keep, *got)
		}
	}
	if utcTimestamp(nil) != nil {
		t.Fatal("nil must stay nil")
	}
}
