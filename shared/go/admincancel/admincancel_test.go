package admincancel

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestRequestValidation(t *testing.T) {
	ok := Request{DecisionID: uuid.NewString(), SubjectKind: "bookings", BookingID: "b1", ReasonCode: "SAFETY_CONCERN", StaffRef: "a", ApprovalID: uuid.NewString(), ApproverRef: "b", RequestedAt: time.Now()}
	for name, mutate := range map[string]func(*Request){
		"kind":              func(r *Request) { r.SubjectKind = "Bookings" },
		"reason":            func(r *Request) { r.ReasonCode = "lower" },
		"approver equals":   func(r *Request) { r.ApproverRef = "a" },
		"approval half":     func(r *Request) { r.ApproverRef = "" },
		"no booking":        func(r *Request) { r.BookingID = "" },
		"no requested time": func(r *Request) { r.RequestedAt = time.Time{} },
	} {
		r := ok
		mutate(&r)
		if err := RequestTx(context.Background(), nil, r); !errors.Is(err, ErrInvalid) {
			t.Fatalf("%s: got %v", name, err)
		}
	}
	if backoff(1) != 15*time.Second || backoff(20) != 30*time.Minute {
		t.Fatal("backoff bounds")
	}
	if !strings.Contains(Schema, "admin_booking_cancellations") || len(SchemaSHA256()) != 64 {
		t.Fatal("schema")
	}
}

func database(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("ADMIN_OWNER_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("ADMIN_OWNER_TEST_DATABASE_URL required")
	}
	ctx := context.Background()
	config, err := pgxpool.ParseConfig(dsn)
	if err != nil || !strings.Contains(config.ConnConfig.Database, "test") {
		t.Fatal("disposable test database required")
	}
	root, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	schema := "admincancel_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err := root.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	config.ConnConfig.RuntimeParams["search_path"] = schema
	pool, err := pgxpool.NewWithConfig(ctx, config)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		pool.Close()
		root.Exec(ctx, "DROP SCHEMA "+schema+" CASCADE")
		root.Close()
	})
	if _, err := pool.Exec(ctx, Schema); err != nil {
		t.Fatal(err)
	}
	return pool
}

func TestPostgresAdminCancelRequestLifecycle(t *testing.T) {
	db := database(t)
	ctx := context.Background()
	now := time.Now().UTC().Add(-time.Minute)
	req := func(booking string) Request {
		return Request{DecisionID: uuid.NewString(), SubjectKind: "bookings", BookingID: booking, ReasonCode: "CUSTOMER_REQUEST", StaffRef: "staff-a", ApprovalID: uuid.NewString(), ApproverRef: "staff-b", RequestedAt: now}
	}
	first := req("b1")
	if err := RequestTx(ctx, db, first); err != nil {
		t.Fatal(err)
	}
	if err := RequestTx(ctx, db, req("b1")); !errors.Is(err, ErrOpen) {
		t.Fatalf("second open request: %v", err)
	}
	if open, err := OpenTx(ctx, db, "bookings", "b1"); err != nil || !open {
		t.Fatal("expected open", err)
	}
	retry := req("b2")
	if err := RequestTx(ctx, db, retry); err != nil {
		t.Fatal(err)
	}
	calls := map[string]int{}
	w := &Worker{DB: db, MaxAttempts: 2, Name: "test", Cancel: func(_ context.Context, c Claimed) (Outcome, error) {
		calls[c.BookingID]++
		if c.BookingID == "b2" {
			return Outcome{}, errors.New("wallet unavailable")
		}
		if c.ApproverRef != "staff-b" || c.StaffRef != "staff-a" {
			t.Fatalf("claimed identity %+v", c)
		}
		return Cancelled("CANCELLED_BY_ADMIN"), nil
	}}
	if n, err := w.RunOnce(ctx); err != nil || n != 2 {
		t.Fatal(n, err)
	}
	var state, outcome string
	db.QueryRow(ctx, `SELECT state,outcome FROM admin_booking_cancellations WHERE decision_id=$1`, first.DecisionID).Scan(&state, &outcome)
	if state != StateCancelled || outcome != "CANCELLED_BY_ADMIN" {
		t.Fatal(state, outcome)
	}
	// The retried request is not due yet; a second pass attempts nothing.
	if n, _ := w.RunOnce(ctx); n != 0 {
		t.Fatalf("backoff ignored: %d", n)
	}
	db.Exec(ctx, `UPDATE admin_booking_cancellations SET next_attempt_at=now()-interval '1 second' WHERE decision_id=$1`, retry.DecisionID)
	w.RunOnce(ctx)
	db.QueryRow(ctx, `SELECT state,outcome FROM admin_booking_cancellations WHERE decision_id=$1`, retry.DecisionID).Scan(&state, &outcome)
	if state != StateFailed || outcome != "RETRIES_EXHAUSTED" || calls["b2"] != 2 {
		t.Fatal(state, outcome, calls)
	}
	// Finished rows are immutable and never deleted; a new request may open.
	if _, err := db.Exec(ctx, `UPDATE admin_booking_cancellations SET outcome='X' WHERE decision_id=$1`, first.DecisionID); err == nil {
		t.Fatal("finished row mutated")
	}
	if _, err := db.Exec(ctx, `DELETE FROM admin_booking_cancellations WHERE decision_id=$1`, first.DecisionID); err == nil {
		t.Fatal("row deleted")
	}
	if err := RequestTx(ctx, db, req("b1")); err != nil {
		t.Fatal("new request after finish", err)
	}
}
