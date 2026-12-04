package tracing

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

type captureExporter struct {
	mu    sync.Mutex
	spans []SpanData
}

func (c *captureExporter) Export(s SpanData) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.spans = append(c.spans, s)
}

func (c *captureExporter) all() []SpanData {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]SpanData(nil), c.spans...)
}

func TestChildSpanRecordsParent(t *testing.T) {
	root := New(true)
	child := root.ChildSpan()
	if child.ParentSpanID != root.SpanID {
		t.Fatalf("parent = %q, want %q", child.ParentSpanID, root.SpanID)
	}
	if strings.Contains(child.TraceParent(), root.SpanID) {
		t.Fatal("traceparent must carry only the span's own id")
	}
}

func TestExportSkipsUnsampledAndNoExporter(t *testing.T) {
	SetExporter(nil)
	Export(New(true), "x", SpanKindInternal, time.Now(), time.Now(), nil, false) // must not panic
	capture := &captureExporter{}
	SetExporter(capture)
	t.Cleanup(func() { SetExporter(nil) })
	Export(New(false), "unsampled", SpanKindInternal, time.Now(), time.Now(), nil, false)
	Export(New(true), "sampled", SpanKindInternal, time.Now(), time.Now(), nil, false)
	spans := capture.all()
	if len(spans) != 1 || spans[0].Name != "sampled" {
		t.Fatalf("spans = %+v", spans)
	}
}

func TestStartSpanExportsWithParent(t *testing.T) {
	capture := &captureExporter{}
	SetExporter(capture)
	t.Cleanup(func() { SetExporter(nil) })
	parent := New(true)
	ctx := WithContext(context.Background(), parent)
	_, end := StartSpan(ctx, observability.NewMetrics(), "svc", "test", "client.wallet", map[string]any{"operation": "/x"})
	end(errors.New("boom"))
	spans := capture.all()
	if len(spans) != 1 {
		t.Fatalf("spans = %d", len(spans))
	}
	got := spans[0]
	if got.ParentSpanID != parent.SpanID || got.TraceID != parent.TraceID || got.Kind != SpanKindClient || !got.Error || got.Attributes["operation"] != "/x" {
		t.Fatalf("span = %+v", got)
	}
}

func TestSQLOperation(t *testing.T) {
	cases := map[string]string{
		"SELECT 1":                              "select",
		"  \n\tinsert into t values ($1)":       "insert",
		"-- comment\nUPDATE t SET a=1":          "update",
		"/* x */ DELETE FROM t":                 "delete",
		"WITH a AS (SELECT 1) SELECT * FROM a":  "with",
		"(SELECT 1) UNION (SELECT 2)":           "select",
		"VACUUM":                                "other",
		"":                                      "other",
		"select_secret_table_name_never_leaks":  "other",
		"-- unterminated comment without break": "other",
	}
	for sql, want := range cases {
		if got := SQLOperation(sql); got != want {
			t.Errorf("SQLOperation(%q) = %q, want %q", sql, got, want)
		}
	}
}

func TestDBTracerRecordsMetricsAndSampledSpan(t *testing.T) {
	capture := &captureExporter{}
	SetExporter(capture)
	t.Cleanup(func() { SetExporter(nil) })
	metrics := observability.NewMetrics()
	tracer := NewDBTracer(metrics, "svc", "test")

	parent := New(true)
	ctx := WithContext(context.Background(), parent)
	qctx := tracer.TraceQueryStart(ctx, nil, pgx.TraceQueryStartData{SQL: "SELECT secret FROM t WHERE id=$1", Args: []any{"org_1"}})
	tracer.TraceQueryEnd(qctx, nil, pgx.TraceQueryEndData{Err: pgx.ErrNoRows})
	qctx = tracer.TraceQueryStart(context.Background(), nil, pgx.TraceQueryStartData{SQL: "UPDATE t SET a=1"})
	tracer.TraceQueryEnd(qctx, nil, pgx.TraceQueryEndData{Err: errors.New("deadlock")})

	if metrics.DurationCount("fleet_partner_db_query_duration", map[string]string{"operation": "select"}) != 1 {
		t.Fatal("select duration not recorded")
	}
	if metrics.CounterValue("fleet_partner_db_query_errors_total", map[string]string{"operation": "select"}) != 0 {
		t.Fatal("no-rows must not count as a query error")
	}
	if metrics.CounterValue("fleet_partner_db_query_errors_total", map[string]string{"operation": "update"}) != 1 {
		t.Fatal("update error not counted")
	}
	spans := capture.all()
	if len(spans) != 1 || spans[0].Name != "db.select" || spans[0].ParentSpanID != parent.SpanID {
		t.Fatalf("spans = %+v (an untraced query must not export)", spans)
	}
	for k, v := range spans[0].Attributes {
		if strings.Contains(v, "secret") || strings.Contains(v, "org_1") {
			t.Fatalf("span attribute %s leaks query text or args: %q", k, v)
		}
	}
}

func TestOTLPExporterPostsJSON(t *testing.T) {
	var (
		mu     sync.Mutex
		bodies []map[string]any
		auth   string
	)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		mu.Lock()
		bodies = append(bodies, body)
		auth = r.Header.Get("Authorization")
		mu.Unlock()
		if r.URL.Path != "/v1/traces" || r.Header.Get("Content-Type") != "application/json" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()

	metrics := observability.NewMetrics()
	exporter := NewOTLPExporter(OTLPOptions{
		Endpoint:      TracesEndpoint(server.URL+"/", ""),
		Headers:       ParseHeaders("Authorization=Bearer%20abc, bad, =x"),
		ServiceName:   "fleet-partner-service",
		Metrics:       metrics,
		BatchSize:     2,
		FlushInterval: time.Hour,
	})
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { exporter.Run(ctx); close(done) }()
	start := time.Unix(1700000000, 0)
	root := New(true)
	exporter.Export(SpanData{TraceID: root.TraceID, SpanID: root.SpanID, Name: "GET /x", Kind: SpanKindServer, Start: start, End: start.Add(time.Second)})
	exporter.Export(SpanData{TraceID: root.TraceID, SpanID: "b", ParentSpanID: root.SpanID, Name: "db.select", Kind: SpanKindClient, Start: start, End: start, Error: true})
	deadline := time.Now().Add(5 * time.Second)
	for metrics.CounterValue("fleet_partner_trace_spans_exported_total", nil) < 2 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	cancel()
	<-done

	if got := metrics.CounterValue("fleet_partner_trace_spans_exported_total", nil); got != 2 {
		t.Fatalf("exported = %v", got)
	}
	mu.Lock()
	defer mu.Unlock()
	if auth != "Bearer abc" {
		t.Fatalf("header = %q", auth)
	}
	rs := bodies[0]["resourceSpans"].([]any)[0].(map[string]any)
	spans := rs["scopeSpans"].([]any)[0].(map[string]any)["spans"].([]any)
	if len(spans) != 2 {
		t.Fatalf("spans = %d", len(spans))
	}
	first := spans[0].(map[string]any)
	if first["traceId"] != root.TraceID || first["startTimeUnixNano"] != "1700000000000000000" || first["kind"].(float64) != 2 {
		t.Fatalf("first span = %+v", first)
	}
	if spans[1].(map[string]any)["status"].(map[string]any)["code"].(float64) != 2 {
		t.Fatal("error span must carry status code 2")
	}
}

func TestOTLPExporterDropsWhenQueueFullAndOnFailure(t *testing.T) {
	metrics := observability.NewMetrics()
	exporter := NewOTLPExporter(OTLPOptions{Endpoint: "http://127.0.0.1:1/v1/traces", Metrics: metrics, QueueSize: 1})
	exporter.Export(SpanData{Name: "a"})
	exporter.Export(SpanData{Name: "b"})
	if metrics.CounterValue("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "queue_full"}) != 1 {
		t.Fatal("full queue must drop, not block")
	}
	exporter.send(context.Background(), []SpanData{{Name: "a"}})
	if metrics.CounterValue("fleet_partner_trace_spans_dropped_total", map[string]string{"reason": "export_failed"}) != 1 {
		t.Fatal("failed export must count dropped spans")
	}
}

func TestTracesEndpointAndValidation(t *testing.T) {
	if TracesEndpoint("", "") != "" {
		t.Fatal("no endpoint means export off")
	}
	if TracesEndpoint("http://c:4318", "") != "http://c:4318/v1/traces" {
		t.Fatal("generic endpoint gets the traces path")
	}
	if TracesEndpoint("http://c:4318", "https://t/x") != "https://t/x" {
		t.Fatal("signal endpoint used as-is")
	}
	if ValidateEndpoint("ftp://x") == nil || ValidateEndpoint("http://") == nil || ValidateEndpoint("https://c:4318/v1/traces") != nil {
		t.Fatal("endpoint validation")
	}
}
