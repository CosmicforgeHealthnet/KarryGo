package observability

import (
	"context"
	"os"
	"runtime"
	"time"
)

// ObserveRuntime periodically publishes Go runtime gauges (Section 65.3):
// goroutines, heap and total memory obtained from the OS, GC cycles and,
// where the platform exposes /proc/self/fd (Linux containers), open file
// descriptors. Runs until ctx is cancelled.
func ObserveRuntime(ctx context.Context, metrics *Metrics, interval time.Duration) {
	if interval <= 0 {
		interval = 15 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	RecordRuntime(metrics)
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			RecordRuntime(metrics)
		}
	}
}

// RecordRuntime takes one runtime sample.
func RecordRuntime(metrics *Metrics) {
	var stats runtime.MemStats
	runtime.ReadMemStats(&stats)
	metrics.SetGauge("fleet_partner_runtime_goroutines", nil, float64(runtime.NumGoroutine()))
	metrics.SetGauge("fleet_partner_runtime_heap_alloc_bytes", nil, float64(stats.HeapAlloc))
	metrics.SetGauge("fleet_partner_runtime_heap_inuse_bytes", nil, float64(stats.HeapInuse))
	metrics.SetGauge("fleet_partner_runtime_memory_sys_bytes", nil, float64(stats.Sys))
	metrics.SetGauge("fleet_partner_runtime_gc_cycles_total", nil, float64(stats.NumGC))
	metrics.SetGauge("fleet_partner_runtime_gc_pause_total_seconds", nil, float64(stats.PauseTotalNs)/1e9)
	if entries, err := os.ReadDir("/proc/self/fd"); err == nil {
		metrics.SetGauge("fleet_partner_runtime_open_fds", nil, float64(len(entries)))
	}
}
