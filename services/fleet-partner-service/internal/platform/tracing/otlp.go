package tracing

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// OTLP/HTTP JSON span exporter (Section 65.4).
//
// The OpenTelemetry protocol accepts protobuf-encoded JSON over HTTP at
// <endpoint>/v1/traces. Encoding that JSON needs nothing beyond the standard
// library, so this exporter ships spans to any OTLP collector without adding
// the OpenTelemetry SDK (and its large dependency tree) to the service.
//
// Behaviour that matters operationally:
//   - Export never blocks a request. Spans go into a bounded queue; a full
//     queue drops the span and counts it (fleet_partner_trace_spans_dropped_total).
//   - Only sampled spans reach the exporter (see Export), so
//     FLEET_PARTNER_TRACE_SAMPLE_RATE bounds the export volume.
//   - A collector outage loses spans, never requests: a failed batch is
//     counted and discarded, not retried indefinitely.

// OTLPOptions configures the exporter.
type OTLPOptions struct {
	// Endpoint is the full traces URL (already resolved by TracesEndpoint).
	Endpoint string
	// Headers are sent on every export request (for example a collector
	// API key). Values are never logged.
	Headers        map[string]string
	ServiceName    string
	ServiceVersion string
	Environment    string
	Metrics        *observability.Metrics
	HTTPClient     *http.Client
	QueueSize      int
	BatchSize      int
	FlushInterval  time.Duration
}

// OTLPExporter batches spans and posts them as OTLP JSON.
type OTLPExporter struct {
	opts  OTLPOptions
	queue chan SpanData
}

// NewOTLPExporter builds an exporter; call Run to start delivery.
func NewOTLPExporter(opts OTLPOptions) *OTLPExporter {
	if opts.QueueSize <= 0 {
		opts.QueueSize = 2048
	}
	if opts.BatchSize <= 0 {
		opts.BatchSize = 256
	}
	if opts.FlushInterval <= 0 {
		opts.FlushInterval = 5 * time.Second
	}
	if opts.HTTPClient == nil {
		opts.HTTPClient = &http.Client{Timeout: 10 * time.Second}
	}
	return &OTLPExporter{opts: opts, queue: make(chan SpanData, opts.QueueSize)}
}

// Export enqueues a span without blocking.
func (e *OTLPExporter) Export(span SpanData) {
	select {
	case e.queue <- span:
	default:
		e.count("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "queue_full"}, 1)
	}
}

// Run delivers batches until ctx is cancelled, then makes one bounded
// attempt to flush what is still queued.
func (e *OTLPExporter) Run(ctx context.Context) {
	ticker := time.NewTicker(e.opts.FlushInterval)
	defer ticker.Stop()
	batch := make([]SpanData, 0, e.opts.BatchSize)
	flush := func(flushCtx context.Context) {
		if len(batch) == 0 {
			return
		}
		e.send(flushCtx, batch)
		batch = batch[:0]
	}
	for {
		select {
		case <-ctx.Done():
			for {
				select {
				case span := <-e.queue:
					batch = append(batch, span)
					if len(batch) >= e.opts.BatchSize {
						shutdownCtx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
						flush(shutdownCtx)
						cancel()
					}
					continue
				default:
				}
				break
			}
			shutdownCtx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			flush(shutdownCtx)
			cancel()
			return
		case span := <-e.queue:
			batch = append(batch, span)
			if len(batch) >= e.opts.BatchSize {
				flush(ctx)
			}
		case <-ticker.C:
			flush(ctx)
		}
	}
}

func (e *OTLPExporter) send(ctx context.Context, batch []SpanData) {
	body, err := json.Marshal(e.payload(batch))
	if err != nil {
		e.count("fleet_partner_trace_export_failures_total", map[string]string{"reason": "encode"}, 1)
		e.count("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "export_failed"}, float64(len(batch)))
		return
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, e.opts.Endpoint, bytes.NewReader(body))
	if err != nil {
		e.count("fleet_partner_trace_export_failures_total", map[string]string{"reason": "request"}, 1)
		e.count("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "export_failed"}, float64(len(batch)))
		return
	}
	req.Header.Set("Content-Type", "application/json")
	for k, v := range e.opts.Headers {
		req.Header.Set(k, v)
	}
	resp, err := e.opts.HTTPClient.Do(req)
	if err != nil {
		e.count("fleet_partner_trace_export_failures_total", map[string]string{"reason": "transport"}, 1)
		e.count("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "export_failed"}, float64(len(batch)))
		return
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	_ = resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		e.count("fleet_partner_trace_export_failures_total", map[string]string{"reason": "status_" + strconv.Itoa(resp.StatusCode/100) + "xx"}, 1)
		e.count("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "export_failed"}, float64(len(batch)))
		return
	}
	e.count("fleet_partner_trace_spans_exported_total", nil, float64(len(batch)))
}

func (e *OTLPExporter) count(name string, labels map[string]string, delta float64) {
	if e.opts.Metrics != nil {
		e.opts.Metrics.IncCounter(name, labels, delta)
	}
}

type otlpValue struct {
	StringValue string `json:"stringValue"`
}

type otlpKeyValue struct {
	Key   string    `json:"key"`
	Value otlpValue `json:"value"`
}

type otlpStatus struct {
	Code int `json:"code"`
}

type otlpSpan struct {
	TraceID           string         `json:"traceId"`
	SpanID            string         `json:"spanId"`
	ParentSpanID      string         `json:"parentSpanId,omitempty"`
	Name              string         `json:"name"`
	Kind              int            `json:"kind"`
	StartTimeUnixNano string         `json:"startTimeUnixNano"`
	EndTimeUnixNano   string         `json:"endTimeUnixNano"`
	Attributes        []otlpKeyValue `json:"attributes,omitempty"`
	Status            otlpStatus     `json:"status"`
}

type otlpScopeSpans struct {
	Scope struct {
		Name string `json:"name"`
	} `json:"scope"`
	Spans []otlpSpan `json:"spans"`
}

type otlpResourceSpans struct {
	Resource struct {
		Attributes []otlpKeyValue `json:"attributes"`
	} `json:"resource"`
	ScopeSpans []otlpScopeSpans `json:"scopeSpans"`
}

type otlpRequest struct {
	ResourceSpans []otlpResourceSpans `json:"resourceSpans"`
}

func keyValues(attrs map[string]string) []otlpKeyValue {
	if len(attrs) == 0 {
		return nil
	}
	out := make([]otlpKeyValue, 0, len(attrs))
	for k, v := range attrs {
		out = append(out, otlpKeyValue{Key: k, Value: otlpValue{StringValue: v}})
	}
	return out
}

func (e *OTLPExporter) payload(batch []SpanData) otlpRequest {
	var resource otlpResourceSpans
	resource.Resource.Attributes = keyValues(map[string]string{
		"service.name":           e.opts.ServiceName,
		"service.version":        e.opts.ServiceVersion,
		"deployment.environment": e.opts.Environment,
	})
	var scope otlpScopeSpans
	scope.Scope.Name = e.opts.ServiceName
	for _, span := range batch {
		status := otlpStatus{Code: 1}
		if span.Error {
			status.Code = 2
		}
		scope.Spans = append(scope.Spans, otlpSpan{
			TraceID:           span.TraceID,
			SpanID:            span.SpanID,
			ParentSpanID:      span.ParentSpanID,
			Name:              span.Name,
			Kind:              int(span.Kind),
			StartTimeUnixNano: strconv.FormatInt(span.Start.UnixNano(), 10),
			EndTimeUnixNano:   strconv.FormatInt(span.End.UnixNano(), 10),
			Attributes:        keyValues(span.Attributes),
			Status:            status,
		})
	}
	resource.ScopeSpans = []otlpScopeSpans{scope}
	return otlpRequest{ResourceSpans: []otlpResourceSpans{resource}}
}

// TracesEndpoint resolves the OTLP traces URL from the standard
// OpenTelemetry variables: a signal-specific endpoint
// (OTEL_EXPORTER_OTLP_TRACES_ENDPOINT) is used as-is; the generic one
// (OTEL_EXPORTER_OTLP_ENDPOINT) gets "/v1/traces" appended. Empty means
// export is off.
func TracesEndpoint(generic string, traces string) string {
	if t := strings.TrimSpace(traces); t != "" {
		return t
	}
	g := strings.TrimSpace(generic)
	if g == "" {
		return ""
	}
	return strings.TrimRight(g, "/") + "/v1/traces"
}

// ValidateEndpoint checks an OTLP URL is absolute http(s).
func ValidateEndpoint(endpoint string) error {
	parsed, err := url.Parse(endpoint)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
		return fmt.Errorf("tracing: OTLP endpoint must be an absolute http(s) URL")
	}
	return nil
}

// ParseHeaders reads OTEL_EXPORTER_OTLP_HEADERS ("k1=v1,k2=v2", values
// URL-encoded per the OpenTelemetry specification). Malformed pairs are
// skipped.
func ParseHeaders(raw string) map[string]string {
	out := map[string]string{}
	for _, pair := range strings.Split(raw, ",") {
		k, v, ok := strings.Cut(pair, "=")
		k = strings.TrimSpace(k)
		if !ok || k == "" {
			continue
		}
		if decoded, err := url.QueryUnescape(strings.TrimSpace(v)); err == nil {
			v = decoded
		}
		out[k] = strings.TrimSpace(v)
	}
	return out
}
