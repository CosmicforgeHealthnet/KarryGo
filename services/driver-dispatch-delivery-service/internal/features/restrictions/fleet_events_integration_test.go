package restrictions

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

	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// TestFleetEventsBecomeEnforcedRestrictions drives the real signed receiver
// (W8, Section 61) against PostgreSQL: Fleet eligibility events land in the
// restriction projection the execution gates consult, redeliveries are
// deduplicated, and an older event cannot undo a newer one.
func TestFleetEventsBecomeEnforcedRestrictions(t *testing.T) {
	dsn := os.Getenv("DISPATCH_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("DISPATCH_TEST_DATABASE_URL is required")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	for table, file := range map[string]string{"dispatch_authority_restrictions": "000039_authority_restrictions.up.sql", "dispatch_fleet_event_inbox": "000081_fleet_event_inbox.up.sql"} {
		var exists bool
		if err = pool.QueryRow(ctx, `SELECT to_regclass('public.'||$1) IS NOT NULL`, table).Scan(&exists); err != nil {
			t.Fatal(err)
		}
		if !exists {
			sql, readErr := os.ReadFile(filepath.Join("..", "..", "..", "migrations", file))
			if readErr != nil {
				t.Fatal(readErr)
			}
			if _, err = pool.Exec(ctx, string(sql)); err != nil {
				t.Fatal(err)
			}
		}
	}

	gin.SetMode(gin.TestMode)
	service := New(pool)
	inbox, err := fleetevents.NewInbox(pool, "dispatch_fleet_event_inbox")
	if err != nil {
		t.Fatal(err)
	}
	handler, err := fleetevents.NewHandler("test", inbox, fleetevents.RestrictionProcessor("DISPATCH", service.FleetEventApplier()))
	if err != nil {
		t.Fatal(err)
	}
	secret := []byte("fleet-events-test-secret")
	router := gin.New()
	fleetevents.Register(router, serviceauth.Secrets{fleetevents.Producer: secret}, handler)

	org := "org_" + uuid.NewString()
	membership := "mem_" + uuid.NewString()
	provider := "prv_" + uuid.NewString()
	vehicle := "veh_" + uuid.NewString()
	deliver := func(eventID, eventType, aggregateType, aggregateID string, version int64, data map[string]any) (int, map[string]any) {
		t.Helper()
		body, _ := json.Marshal(map[string]any{
			"eventId": eventID, "eventType": eventType, "schemaVersion": 1, "occurredAt": time.Now().UTC(),
			"producer": "fleet-partner-service", "organizationId": org,
			"aggregate": map[string]any{"type": aggregateType, "id": aggregateID, "version": version},
			"actor":     map[string]any{"type": "staff", "id": "stf_1"}, "correlationId": "corr", "data": data,
			"metadata": map[string]any{"classification": "internal", "retentionClass": "operational", "backfill": false},
		})
		req := httptest.NewRequest(http.MethodPost, fleetevents.IngestPath, bytes.NewReader(body))
		if err := serviceauth.SignRequest(req, fleetevents.Producer, secret, body, time.Now().UTC()); err != nil {
			t.Fatal(err)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}
	restricted := func(orgID, subjectType, ref string) bool {
		t.Helper()
		value, err := service.Restricted(ctx, orgID, subjectType, ref)
		if err != nil {
			t.Fatal(err)
		}
		return value
	}

	suspend := "evt_" + uuid.NewString()
	if code, out := deliver(suspend, "organization.suspended", "organization", org, 3, map[string]any{"status": "SUSPENDED"}); code != 200 {
		t.Fatalf("suspend: %d %v", code, out)
	}
	if !restricted(org, "ORGANIZATION", org) {
		t.Fatal("suspended organization must be restricted")
	}
	if code, out := deliver(suspend, "organization.suspended", "organization", org, 3, map[string]any{"status": "SUSPENDED"}); code != 200 || out["data"].(map[string]any)["duplicate"] != true {
		t.Fatalf("redelivery must be a duplicate: %d %v", code, out)
	}
	if code, _ := deliver("evt_"+uuid.NewString(), "organization.status_changed", "organization", org, 4, map[string]any{"status": "REINSTATED"}); code != 200 {
		t.Fatalf("reinstate: %d", code)
	}
	if restricted(org, "ORGANIZATION", org) {
		t.Fatal("reinstated organization must be cleared")
	}
	// An older suspension delivered late is superseded, not re-applied.
	if code, _ := deliver("evt_"+uuid.NewString(), "organization.suspended", "organization", org, 2, nil); code != 200 {
		t.Fatalf("late event: %d", code)
	}
	if restricted(org, "ORGANIZATION", org) {
		t.Fatal("an older event must not undo a newer reinstatement")
	}

	if code, _ := deliver("evt_"+uuid.NewString(), "provider_membership.suspended", "provider_membership", membership, 1,
		map[string]any{"membershipId": membership, "providerId": provider, "serviceCategory": "DISPATCH"}); code != 200 {
		t.Fatalf("membership suspend: %d", code)
	}
	if !restricted(org, "PROVIDER", membership) {
		t.Fatal("suspended membership must be restricted for its organization")
	}
	if restricted("", "PROVIDER", provider) {
		t.Fatal("a membership restriction must not restrict the provider's independent work")
	}
	if code, out := deliver("evt_"+uuid.NewString(), "provider_membership.ended", "provider_membership", "mem_other", 1,
		map[string]any{"serviceCategory": "TAXI"}); code != 200 || out["data"].(map[string]any)["outcome"] != "IGNORED:OTHER_SERVICE_CATEGORY" {
		t.Fatalf("another category's membership must be ignored: %d %v", code, out)
	}

	if code, _ := deliver("evt_"+uuid.NewString(), "organization.asset.blocked", "asset", "ast_1", 1,
		map[string]any{"platformVehicleReference": vehicle}); code != 200 {
		t.Fatalf("asset blocked: %d", code)
	}
	if !restricted("", "ASSET", vehicle) {
		t.Fatal("blocked vehicle must be restricted")
	}
	if code, out := deliver("evt_"+uuid.NewString(), "invoice.paid", "invoice", "inv_1", 1, nil); code != 200 || out["data"].(map[string]any)["outcome"] != "IGNORED:NOT_ELIGIBILITY_EVENT" {
		t.Fatalf("unrelated event must be accepted and ignored: %d %v", code, out)
	}
	var rows int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM dispatch_fleet_event_inbox WHERE organization_id=$1`, org).Scan(&rows); err != nil || rows != 7 {
		t.Fatalf("inbox rows=%d err=%v", rows, err)
	}
}
