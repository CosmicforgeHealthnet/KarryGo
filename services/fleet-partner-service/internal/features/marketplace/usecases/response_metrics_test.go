package usecases

import (
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

func TestObserveAssignmentResponseRecordsLatencyByServiceType(t *testing.T) {
	now := time.Date(2026, 12, 3, 12, 0, 0, 0, time.UTC)
	metrics := observability.NewMetrics()
	s := &Service{opts: Options{Metrics: metrics, Now: func() time.Time { return now }}}
	s.observeAssignmentResponse(&models.Assignment{SourceService: "driver-hauling-service", CreatedAt: now.Add(-40 * time.Second)}, "accepted")
	s.observeAssignmentResponse(&models.Assignment{SourceService: "unknown-service", CreatedAt: now.Add(-time.Second)}, "expired")
	s.observeAssignmentResponse(nil, "declined")

	labels := map[string]string{"service_type": "hauling", "outcome": "accepted"}
	if metrics.CounterValue("fleet_partner_assignment_responses_total", labels) != 1 ||
		metrics.DurationCount("fleet_partner_assignment_response_latency", labels) != 1 {
		t.Fatal("hauling acceptance not recorded")
	}
	if metrics.CounterValue("fleet_partner_assignment_responses_total", map[string]string{"service_type": "other", "outcome": "expired"}) != 1 {
		t.Fatal("unknown authority must map to other")
	}
	for source, want := range map[string]string{"driver-dispatch-delivery-service": "dispatch", "driver-taxi-service": "taxi"} {
		if got := assignmentServiceType(source); got != want {
			t.Errorf("%s = %s", source, got)
		}
	}
}
