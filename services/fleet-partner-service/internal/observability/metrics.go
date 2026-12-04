// Package observability retains Fleet's existing instrumentation API.
package observability

import platform "cosmicforge/logistics/shared/go/observability"

type Metrics = platform.Metrics

// Histogram bounds, in seconds, for Fleet's latency families (Section 65.2:
// a P95/P99 objective is only measurable from a real histogram).
var (
	// HTTPLatencyBuckets covers API request latency (5ms..10s).
	HTTPLatencyBuckets = platform.DefaultLatencyBuckets
	// DBLatencyBuckets covers single-statement latency (1ms..5s).
	DBLatencyBuckets = []float64{0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5}
	// AssignmentResponseBuckets covers how long a provider takes to accept
	// or decline an offered assignment (1s..1h).
	AssignmentResponseBuckets = []float64{1, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600}
)

// NewMetrics returns the Fleet registry with histogram buckets registered for
// every latency family the SLOs and alert rules read.
func NewMetrics() *Metrics {
	m := platform.NewMetrics()
	m.SetDurationBuckets("fleet_partner_http_request_duration", HTTPLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_db_query_duration", DBLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_span_duration", HTTPLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_client_call_duration", HTTPLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_source_command_duration", HTTPLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_webhook_delivery_latency", HTTPLatencyBuckets)
	m.SetDurationBuckets("fleet_partner_assignment_response_latency", AssignmentResponseBuckets)
	return m
}
