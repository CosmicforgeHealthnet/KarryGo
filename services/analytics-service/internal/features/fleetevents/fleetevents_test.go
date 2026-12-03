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

	"cosmicforge/logistics/services/analytics-service/internal/database"
	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/serviceauth"
)

func TestFleetEventsAreStoredCuratedOnce(t *testing.T) {
	dsn := os.Getenv("ANALYTICS_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("ANALYTICS_TEST_DATABASE_URL is required")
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
	secret := []byte("fleet-to-analytics")
	if err = Register(router, serviceauth.Secrets{fleetevents.Producer: secret, "vendor-service": []byte("v")}, pool); err != nil {
		t.Fatal(err)
	}
	org := "org_" + uuid.NewString()
	send := func(id, classification, retention string) int {
		body, _ := json.Marshal(map[string]any{"eventId": id, "eventType": "organization.activated", "schemaVersion": 1,
			"occurredAt": time.Now().UTC(), "producer": fleetevents.Producer, "organizationId": org,
			"aggregate": map[string]any{"type": "organization", "id": org, "version": 2},
			"actor":     map[string]any{"type": "staff", "id": "stf_secret"}, "correlationId": "c",
			"data":     map[string]any{"contactEmail": "ops@example.invalid", "status": "ACTIVE"},
			"metadata": map[string]any{"classification": classification, "retentionClass": retention, "backfill": false}})
		req := httptest.NewRequest(http.MethodPost, fleetevents.IngestPath, bytes.NewReader(body))
		_ = serviceauth.SignRequest(req, fleetevents.Producer, secret, body, time.Now().UTC())
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w.Code
	}
	open, personal := "evt_"+uuid.NewString(), "evt_"+uuid.NewString()
	for _, c := range []int{send(open, "internal", "operational"), send(open, "internal", "operational"), send(personal, "internal", "personal")} {
		if c != http.StatusOK {
			t.Fatalf("delivery status %d", c)
		}
	}
	var count int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM analytics_fleet_events WHERE organization_id=$1`, org).Scan(&count); err != nil || count != 2 {
		t.Fatalf("stored %d rows, want 2 (duplicate ignored): %v", count, err)
	}
	var data, actor string
	if err = pool.QueryRow(ctx, `SELECT envelope->>'data', COALESCE(envelope->'actor'->>'id','') FROM analytics_fleet_events WHERE event_id=$1`, personal).Scan(&data, &actor); err != nil {
		t.Fatal(err)
	}
	if data != "{}" || actor != "" {
		t.Fatalf("personal event must be stored without payload or actor id: data=%s actor=%q", data, actor)
	}
	if err = pool.QueryRow(ctx, `SELECT envelope->'data'->>'status' FROM analytics_fleet_events WHERE event_id=$1`, open).Scan(&data); err != nil || data != "ACTIVE" {
		t.Fatalf("operational payload kept: %s %v", data, err)
	}
}
