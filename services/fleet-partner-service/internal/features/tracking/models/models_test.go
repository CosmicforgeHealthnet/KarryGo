package models

import (
	"testing"
	"time"
)

func TestTrackingFreshnessAndGap(t *testing.T) {
	now := time.Now()
	if got := Freshness(now.Add(-time.Minute), now, 2*time.Minute, 10*time.Minute, false); got != Fresh {
		t.Fatal(got)
	}
	if got := Freshness(now.Add(-5*time.Minute), now, 2*time.Minute, 10*time.Minute, false); got != Aging {
		t.Fatal(got)
	}
	if got := Freshness(now.Add(-20*time.Minute), now, 2*time.Minute, 10*time.Minute, false); got != Stale {
		t.Fatal(got)
	}
	if got := Freshness(time.Time{}, now, 2*time.Minute, 10*time.Minute, false); got != Unknown {
		t.Fatal(got)
	}
	if got := Freshness(now, now, 2*time.Minute, 10*time.Minute, true); got != Gapped {
		t.Fatal(got)
	}
}

func TestProjectionKeyRoundTrips(t *testing.T) {
	source, trip, ok := SplitProjectionKey(ProjectionKey("driver-hauling-service", "trip|1"))
	if !ok || source != "driver-hauling-service" || trip != "trip|1" {
		t.Fatalf("split = %q %q %v", source, trip, ok)
	}
}

// TestProjectionChange names the kind of change an event applies (X3,
// Section 61.3 trip_projection.*).
func TestProjectionChange(t *testing.T) {
	lat, lon, lat2 := 6.5, 3.3, 6.6
	cases := []struct {
		priorStatus string
		priorLat    *float64
		event       TrackingEvent
		want        string
	}{
		{"IN_PROGRESS", &lat, TrackingEvent{OperationalStatus: "IN_PROGRESS", Latitude: &lat, Longitude: &lon}, ""},
		{"IN_PROGRESS", &lat, TrackingEvent{OperationalStatus: "IN_PROGRESS", Latitude: &lat2, Longitude: &lon}, "LOCATION_UPDATED"},
		{"IN_PROGRESS", &lat, TrackingEvent{OperationalStatus: "AT_PICKUP", Latitude: &lat, Longitude: &lon}, "STATE_CHANGED"},
		{"IN_PROGRESS", &lat, TrackingEvent{OperationalStatus: "DELIVERED"}, "COMPLETED"},
		{"IN_PROGRESS", &lat, TrackingEvent{OperationalStatus: "CANCELLED"}, "CANCELLED"},
		{"COMPLETED", &lat, TrackingEvent{OperationalStatus: "COMPLETED", Latitude: &lat, Longitude: &lon}, ""},
	}
	for i, c := range cases {
		if got := ProjectionChange(c.priorStatus, c.priorLat, &lon, c.event); got != c.want {
			t.Errorf("case %d = %q, want %q", i, got, c.want)
		}
	}
}
