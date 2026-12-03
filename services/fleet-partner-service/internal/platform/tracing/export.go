package tracing

import (
	"sync/atomic"
	"time"
)

// SpanKind follows the OpenTelemetry span kind numbering, so an exporter can
// pass it through unchanged.
type SpanKind int

const (
	SpanKindInternal SpanKind = 1
	SpanKindServer   SpanKind = 2
	SpanKindClient   SpanKind = 3
)

// SpanData is one finished span handed to an Exporter. Attributes must be
// bounded and non-sensitive: route templates, operation names, status codes,
// service names -- never a raw ID, SQL text, URL query or personal data.
type SpanData struct {
	TraceID      string
	SpanID       string
	ParentSpanID string
	Name         string
	Kind         SpanKind
	Start        time.Time
	End          time.Time
	Attributes   map[string]string
	Error        bool
}

// Exporter receives finished, sampled spans. Export must never block the
// caller: an implementation buffers and drops rather than slowing a request.
type Exporter interface {
	Export(SpanData)
}

type exporterHolder struct{ exporter Exporter }

var activeExporter atomic.Pointer[exporterHolder]

// SetExporter installs the process-wide span exporter. Nil removes it, which
// returns tracing to its log-and-metrics-only behaviour.
func SetExporter(e Exporter) {
	if e == nil {
		activeExporter.Store(nil)
		return
	}
	activeExporter.Store(&exporterHolder{exporter: e})
}

// Exporting reports whether a span exporter is installed.
func Exporting() bool { return activeExporter.Load() != nil }

// Export hands a finished span to the installed exporter. Unsampled spans
// and calls with no exporter installed are no-ops, so call sites never need
// to check either condition themselves.
func Export(tc Context, name string, kind SpanKind, start, end time.Time, attributes map[string]string, failed bool) {
	holder := activeExporter.Load()
	if holder == nil || tc.IsZero() || !tc.Sampled {
		return
	}
	holder.exporter.Export(SpanData{
		TraceID:      tc.TraceID,
		SpanID:       tc.SpanID,
		ParentSpanID: tc.ParentSpanID,
		Name:         name,
		Kind:         kind,
		Start:        start,
		End:          end,
		Attributes:   attributes,
		Error:        failed,
	})
}
