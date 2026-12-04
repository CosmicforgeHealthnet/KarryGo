package events

import (
	"sync/atomic"

	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// Section 65.3 inbox delivery accounting.
//
// Inboxes are constructed in several features (stream consumer, document
// and finance ingestion), so the registry is installed once per process with
// SetInboxMetrics rather than threaded through every constructor.
// fleet_partner_inbox_deliveries_total{consumer,result} counts each
// delivery attempt: accepted (first delivery), duplicate (already
// processed; acknowledged without reprocessing), redelivered (a failed or
// interrupted delivery reclaimed) and payload_mismatch (same event id,
// different payload -- a contract or security error). Consumer names are
// fixed code-level identities (optionally prefixed by the producing service),
// never event or tenant identifiers.

var inboxMetrics atomic.Pointer[observability.Metrics]

// SetInboxMetrics installs the registry inbox deliveries are counted in.
func SetInboxMetrics(m *observability.Metrics) { inboxMetrics.Store(m) }

func recordInboxDelivery(consumer string, result string) {
	if m := inboxMetrics.Load(); m != nil {
		m.IncCounter("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": consumer, "result": result}, 1)
	}
}
