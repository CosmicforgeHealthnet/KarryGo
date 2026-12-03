package observability

import (
	"strings"
	"sync"
	"testing"
	"time"
)

func TestSnapshotReplacementClearsStaleLabels(t *testing.T) {
	m := NewMetrics()
	m.SetGauge("queue_depth", map[string]string{"status": "queued"}, 4)
	m.ReplaceGauges("queue_depth", []GaugeSample{{Labels: map[string]string{"status": "queued"}, Value: 0}})
	if strings.Contains(m.Render(), " 4") {
		t.Fatal("stale nonzero backlog")
	}
	m.ReplaceGauges("queue_depth", nil)
	if strings.Contains(m.Render(), "queue_depth") {
		t.Fatal("stale series remains")
	}
}

func TestRegistryConcurrentSnapshotAndCounter(t *testing.T) {
	m := NewMetrics()
	var wg sync.WaitGroup
	for n := 0; n < 100; n++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			m.IncCounter("attempts", nil, 1)
			m.ReplaceGauges("depth", []GaugeSample{{Value: 0}})
			_ = m.Render()
		}()
	}
	wg.Wait()
	if m.CounterValue("attempts", nil) != 100 {
		t.Fatal("lost counter updates")
	}
}

func TestDurationWithoutBucketsRendersUnchanged(t *testing.T) {
	m := NewMetrics()
	m.ObserveDuration("op", map[string]string{"route": "/x"}, 20*time.Millisecond)
	out := m.Render()
	if strings.Contains(out, "_bucket") {
		t.Fatalf("family without buckets must not render buckets:\n%s", out)
	}
	for _, want := range []string{`op_seconds_count{route="/x"} 1`, `op_seconds_sum{route="/x"} 0.02`} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in:\n%s", want, out)
		}
	}
}

func TestDurationBucketsAreCumulative(t *testing.T) {
	m := NewMetrics()
	m.SetDurationBuckets("op", []float64{0.1, 0.01, 0.01, -1, 1})
	m.ObserveDuration("op", map[string]string{"route": "/x"}, 5*time.Millisecond)
	m.ObserveDuration("op", map[string]string{"route": "/x"}, 50*time.Millisecond)
	m.ObserveDuration("op", map[string]string{"route": "/x"}, 3*time.Second)
	m.ObserveDuration("op", nil, 50*time.Millisecond)
	out := m.Render()
	for _, want := range []string{
		`op_seconds_bucket{route="/x",le="0.01"} 1`,
		`op_seconds_bucket{route="/x",le="0.1"} 2`,
		`op_seconds_bucket{route="/x",le="1"} 2`,
		`op_seconds_bucket{route="/x",le="+Inf"} 3`,
		`op_seconds_count{route="/x"} 3`,
		`op_seconds_bucket{le="0.1"} 1`,
		`op_seconds_bucket{le="+Inf"} 1`,
	} {
		if !strings.Contains(out, want+"\n") {
			t.Fatalf("missing %q in:\n%s", want, out)
		}
	}
	if m.DurationCount("op", map[string]string{"route": "/x"}) != 3 {
		t.Fatal("duration count")
	}
}
