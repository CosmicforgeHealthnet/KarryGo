package fleetevents

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/notification-service/internal/database"
	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/serviceauth"
)

func TestFleetEventsAreAuditedOnceAndOnlyFromFleet(t *testing.T) {
	dsn := os.Getenv("NOTIFICATION_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("NOTIFICATION_TEST_DATABASE_URL is required")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	previous, _ := os.Getwd()
	if err = os.Chdir(filepath.Join("..", "..", "..")); err != nil {
		t.Fatal(err)
	}
	err = database.ApplyMigrations(ctx, pool)
	_ = os.Chdir(previous)
	if err != nil {
		t.Fatal(err)
	}
	gin.SetMode(gin.TestMode)
	router := gin.New()
	secret := []byte("fleet-to-notification")
	if err = Register(router, secret, pool); err != nil {
		t.Fatal(err)
	}
	id := "evt_" + uuid.NewString()
	body, _ := json.Marshal(map[string]any{"eventId": id, "eventType": "provider_membership.activated", "schemaVersion": 1,
		"occurredAt": time.Now().UTC(), "producer": fleetevents.Producer, "organizationId": "org_1",
		"aggregate": map[string]any{"type": "provider_membership", "id": "mem_1", "version": 1},
		"actor":     map[string]any{"type": "staff", "id": "stf_1"}, "correlationId": "c",
		"data":     map[string]any{"phone": "+2348000000000"},
		"metadata": map[string]any{"classification": "confidential", "retentionClass": "personal", "backfill": true}})
	deliver := func(caller string, key []byte) int {
		req := httptest.NewRequest(http.MethodPost, fleetevents.IngestPath, bytes.NewReader(body))
		_ = serviceauth.SignRequest(req, caller, key, body, time.Now().UTC())
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w.Code
	}
	if c := deliver(fleetevents.Producer, secret); c != http.StatusOK {
		t.Fatalf("first delivery %d", c)
	}
	if c := deliver(fleetevents.Producer, secret); c != http.StatusOK {
		t.Fatalf("redelivery %d", c)
	}
	if c := deliver("vendor-service", []byte("other")); c != http.StatusForbidden && c != http.StatusUnauthorized {
		t.Fatalf("non-Fleet caller %d", c)
	}
	var count int
	var data string
	var backfill bool
	if err = pool.QueryRow(ctx, `SELECT count(*), max(envelope->>'data'), bool_or(backfill) FROM notification_fleet_event_inbox WHERE event_id=$1`, id).Scan(&count, &data, &backfill); err != nil {
		t.Fatal(err)
	}
	if count != 1 || data != "{}" || !backfill {
		t.Fatalf("count=%d data=%s backfill=%v", count, data, backfill)
	}
}
