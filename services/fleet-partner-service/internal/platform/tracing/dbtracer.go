package tracing

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// DBTracer instruments every query on the dedicated pool (pgx.QueryTracer).
//
// For each query it records:
//   - fleet_partner_db_query_duration_seconds{operation} (histogram) and
//     fleet_partner_db_query_errors_total{operation}; operation is the SQL
//     verb (select, insert, update, delete, ...), never the statement text,
//     so the label stays bounded;
//   - a client span "db.<operation>" handed to the span exporter when the
//     request's trace is sampled (no exporter installed: no-op);
//   - one "db_slow_query" log line when a query is slower than SlowThreshold.
//
// SQL text and bind arguments are never recorded anywhere: both can carry
// tenant data.
type DBTracer struct {
	Metrics       *observability.Metrics
	Service       string
	Environment   string
	SlowThreshold time.Duration
}

type dbQueryKey struct{}

type dbQueryState struct {
	start     time.Time
	operation string
	span      Context
}

// NewDBTracer builds the pool tracer with a 500ms slow-query threshold.
func NewDBTracer(metrics *observability.Metrics, service, environment string) *DBTracer {
	return &DBTracer{Metrics: metrics, Service: service, Environment: environment, SlowThreshold: 500 * time.Millisecond}
}

// TraceQueryStart implements pgx.QueryTracer.
func (t *DBTracer) TraceQueryStart(ctx context.Context, _ *pgx.Conn, data pgx.TraceQueryStartData) context.Context {
	state := &dbQueryState{start: time.Now(), operation: SQLOperation(data.SQL)}
	if parent, ok := FromContext(ctx); ok {
		state.span = parent.ChildSpan()
	}
	return context.WithValue(ctx, dbQueryKey{}, state)
}

// TraceQueryEnd implements pgx.QueryTracer.
func (t *DBTracer) TraceQueryEnd(ctx context.Context, _ *pgx.Conn, data pgx.TraceQueryEndData) {
	state, ok := ctx.Value(dbQueryKey{}).(*dbQueryState)
	if !ok {
		return
	}
	end := time.Now()
	duration := end.Sub(state.start)
	failed := data.Err != nil && !errors.Is(data.Err, pgx.ErrNoRows)
	labels := map[string]string{"operation": state.operation}
	if t.Metrics != nil {
		t.Metrics.ObserveDuration("fleet_partner_db_query_duration", labels, duration)
		if failed {
			t.Metrics.IncCounter("fleet_partner_db_query_errors_total", labels, 1)
		}
	}
	if !state.span.IsZero() {
		Export(state.span, "db."+state.operation, SpanKindClient, state.start, end,
			map[string]string{"db.system": "postgresql", "db.operation": state.operation}, failed)
	}
	if t.SlowThreshold > 0 && duration >= t.SlowThreshold {
		fields := map[string]any{"operation": state.operation, "durationMs": duration.Milliseconds()}
		if !state.span.IsZero() {
			fields["traceId"] = state.span.TraceID
			fields["spanId"] = state.span.SpanID
		}
		observability.Log(t.Service, t.Environment, "warn", "db_slow_query", fields)
	}
}

var sqlOperations = map[string]bool{
	"select": true, "insert": true, "update": true, "delete": true, "with": true,
	"begin": true, "commit": true, "rollback": true, "savepoint": true, "release": true,
	"lock": true, "set": true, "show": true, "truncate": true, "copy": true,
	"create": true, "alter": true, "drop": true, "values": true, "notify": true,
}

// SQLOperation returns the lower-case leading SQL verb of a statement,
// skipping whitespace and comments, or "other" for anything outside a fixed
// vocabulary (keeping the metric label bounded).
func SQLOperation(sql string) string {
	s := sql
	for {
		s = strings.TrimLeft(s, " \t\r\n(")
		switch {
		case strings.HasPrefix(s, "--"):
			if i := strings.IndexByte(s, '\n'); i >= 0 {
				s = s[i+1:]
				continue
			}
			return "other"
		case strings.HasPrefix(s, "/*"):
			if i := strings.Index(s, "*/"); i >= 0 {
				s = s[i+2:]
				continue
			}
			return "other"
		}
		break
	}
	end := 0
	for end < len(s) && ((s[end] >= 'a' && s[end] <= 'z') || (s[end] >= 'A' && s[end] <= 'Z')) {
		end++
	}
	if end < len(s) && (s[end] == '_' || (s[end] >= '0' && s[end] <= '9')) {
		return "other"
	}
	verb := strings.ToLower(s[:end])
	if sqlOperations[verb] {
		return verb
	}
	return "other"
}
