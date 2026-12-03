// Package observability shares the existing Fleet metrics registry with other
// platform services. It is a dependency-free counter/gauge/duration store
// rendered in Prometheus-style text. Each service owns its export boundary.
// Labels must be
// low-cardinality: route templates, methods, statuses and service names —
// never raw IDs, organization names or personal information.
package observability

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Metrics is a concurrency-safe in-memory metrics registry.
type Metrics struct {
	mu        sync.Mutex
	counters  map[string]float64
	gauges    map[string]float64
	durations map[string]*durationSummary
	// buckets holds the cumulative histogram upper bounds (in seconds) of the
	// duration families a service opted into with SetDurationBuckets. A
	// family with no entry renders exactly as before (_count and _sum only),
	// so services that never call SetDurationBuckets see no output change.
	buckets map[string][]float64
}

type durationSummary struct {
	count   uint64
	sum     time.Duration
	buckets []uint64 // cumulative per bound; nil when the family has no buckets
}

// DefaultLatencyBuckets are request-latency upper bounds in seconds, wide
// enough to read a P95/P99 for an HTTP API from 5ms to 10s.
var DefaultLatencyBuckets = []float64{0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10}

// NewMetrics creates an empty registry.
func NewMetrics() *Metrics {
	return &Metrics{
		counters:  map[string]float64{},
		gauges:    map[string]float64{},
		durations: map[string]*durationSummary{},
		buckets:   map[string][]float64{},
	}
}

// SetDurationBuckets makes a duration family (the name passed to
// ObserveDuration, without the _seconds suffix) render as a cumulative
// Prometheus histogram: one name_seconds_bucket{le="..."} series per bound
// plus le="+Inf", alongside the existing _count and _sum. Bounds are in
// seconds; non-positive, NaN and duplicate bounds are dropped. Series that
// were observed before this call keep rendering without buckets, so register
// buckets at start-up, before the first observation.
func (m *Metrics) SetDurationBuckets(name string, bounds []float64) {
	clean := make([]float64, 0, len(bounds))
	for _, b := range bounds {
		if b > 0 && b == b {
			clean = append(clean, b)
		}
	}
	sort.Float64s(clean)
	out := clean[:0]
	for i, b := range clean {
		if i == 0 || b != clean[i-1] {
			out = append(out, b)
		}
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(out) == 0 {
		delete(m.buckets, name)
		return
	}
	m.buckets[name] = append([]float64(nil), out...)
}

// key renders `name{k1="v1",k2="v2"}` with sorted label keys.
func key(name string, labels map[string]string) string {
	if len(labels) == 0 {
		return name
	}
	keys := make([]string, 0, len(labels))
	for k := range labels {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	parts := make([]string, 0, len(keys))
	for _, k := range keys {
		parts = append(parts, fmt.Sprintf("%s=%q", k, labels[k]))
	}
	return name + "{" + strings.Join(parts, ",") + "}"
}

// IncCounter adds delta to a counter.
func (m *Metrics) IncCounter(name string, labels map[string]string, delta float64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.counters[key(name, labels)] += delta
}

// SetGauge sets a gauge to value.
func (m *Metrics) SetGauge(name string, labels map[string]string, value float64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.gauges[key(name, labels)] = value
}

// GaugeSample describes a single bounded series in a durable snapshot.
type GaugeSample struct {
	Labels map[string]string
	Value  float64
}

// ReplaceGauges publishes one complete family atomically. Absent series are
// removed, so expired/drained backlogs do not retain stale values forever.
func (m *Metrics) ReplaceGauges(name string, samples []GaugeSample) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for k := range m.gauges {
		if k == name || strings.HasPrefix(k, name+"{") {
			delete(m.gauges, k)
		}
	}
	for _, sample := range samples {
		m.gauges[key(name, sample.Labels)] = sample.Value
	}
}

// AddGauge adjusts a gauge by delta (for active-request style gauges).
func (m *Metrics) AddGauge(name string, labels map[string]string, delta float64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.gauges[key(name, labels)] += delta
}

// ObserveDuration records one observation of a latency metric.
func (m *Metrics) ObserveDuration(name string, labels map[string]string, d time.Duration) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(name, labels)
	summary, ok := m.durations[k]
	if !ok {
		summary = &durationSummary{}
		if bounds := m.buckets[name]; len(bounds) > 0 {
			summary.buckets = make([]uint64, len(bounds))
		}
		m.durations[k] = summary
	}
	summary.count++
	summary.sum += d
	if summary.buckets != nil {
		seconds := d.Seconds()
		for i, bound := range m.buckets[name] {
			if i >= len(summary.buckets) {
				break
			}
			if seconds <= bound {
				summary.buckets[i]++
			}
		}
	}
}

// GaugeValue returns the current value of a gauge (for tests).
func (m *Metrics) GaugeValue(name string, labels map[string]string) float64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.gauges[key(name, labels)]
}

// DurationCount returns how many observations a duration series holds (for
// tests).
func (m *Metrics) DurationCount(name string, labels map[string]string) uint64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	if s, ok := m.durations[key(name, labels)]; ok {
		return s.count
	}
	return 0
}

// CounterValue returns the current value of a counter (for tests).
func (m *Metrics) CounterValue(name string, labels map[string]string) float64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.counters[key(name, labels)]
}

// Render produces the text exposition of every metric, sorted for stability.
func (m *Metrics) Render() string {
	m.mu.Lock()
	defer m.mu.Unlock()

	var b strings.Builder
	lines := make([]string, 0, len(m.counters)+len(m.gauges)+2*len(m.durations))
	for k, v := range m.counters {
		lines = append(lines, fmt.Sprintf("%s %g", k, v))
	}
	for k, v := range m.gauges {
		lines = append(lines, fmt.Sprintf("%s %g", k, v))
	}
	for k, s := range m.durations {
		name, labels := splitKey(k)
		lines = append(lines, fmt.Sprintf("%s_seconds_count%s %d", name, labels, s.count))
		lines = append(lines, fmt.Sprintf("%s_seconds_sum%s %g", name, labels, s.sum.Seconds()))
		if s.buckets != nil {
			bounds := m.buckets[name]
			for i, count := range s.buckets {
				if i >= len(bounds) {
					break
				}
				le := strconv.FormatFloat(bounds[i], 'g', -1, 64)
				lines = append(lines, fmt.Sprintf("%s_seconds_bucket%s %d", name, withLabel(labels, "le", le), count))
			}
			lines = append(lines, fmt.Sprintf("%s_seconds_bucket%s %d", name, withLabel(labels, "le", "+Inf"), s.count))
		}
	}
	sort.Strings(lines)
	for _, line := range lines {
		b.WriteString(line)
		b.WriteByte('\n')
	}
	return b.String()
}

// withLabel appends one label to a rendered `{k="v",...}` label set.
func withLabel(labels string, name string, value string) string {
	pair := fmt.Sprintf("%s=%q", name, value)
	if labels == "" {
		return "{" + pair + "}"
	}
	return labels[:len(labels)-1] + "," + pair + "}"
}

func splitKey(k string) (name string, labels string) {
	if idx := strings.IndexByte(k, '{'); idx >= 0 {
		return k[:idx], k[idx:]
	}
	return k, ""
}
