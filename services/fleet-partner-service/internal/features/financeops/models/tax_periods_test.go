package models

import (
	"testing"
	"time"
)

func TestTaxPeriodBoundsUseTheOrganizationTimezone(t *testing.T) {
	lagos, err := time.LoadLocation("Africa/Lagos")
	if err != nil {
		t.Skip("no tz database")
	}
	start, end, err := TaxPeriodBounds("2026-12", lagos)
	if err != nil {
		t.Fatal(err)
	}
	if want := time.Date(2026, 11, 30, 23, 0, 0, 0, time.UTC); !start.Equal(want) {
		t.Fatalf("start = %s, want %s", start, want)
	}
	if want := time.Date(2026, 12, 31, 23, 0, 0, 0, time.UTC); !end.Equal(want) {
		t.Fatalf("end = %s, want %s", end, want)
	}
	// 23:30 UTC on 31 Dec is already January in Lagos.
	if got := TaxPeriodKeyAt(time.Date(2026, 12, 31, 23, 30, 0, 0, time.UTC), lagos); got != "2027-01" {
		t.Fatalf("key = %s", got)
	}
	for _, bad := range []string{"2026-13", "2026-1", "26-01", "", "2026-00"} {
		if _, _, err := TaxPeriodBounds(bad, lagos); err == nil {
			t.Fatalf("%q accepted", bad)
		}
	}
}
