package migrations_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/commercemission"
	"cosmicforge/logistics/shared/go/geo"
)

// searchingMission turns the operational fixture back into an unassigned
// mission whose rider search is live.
func searchingMission(t *testing.T, pool *pgxpool.Pool, broadcastStatus string) operationalFixture {
	t.Helper()
	ctx := context.Background()
	f := seedOperationalFixture(t, pool)
	if _, err := pool.Exec(ctx, `UPDATE commerce_missions SET runtime_state='SEARCHING',queue_state='SEARCHING',
		trip_id=NULL,current_provider_id=NULL WHERE id=$1`, f.missionID); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO request_broadcasts(booking_id,broadcast_radius_km,expires_at,booking_payload,status,accepted_by_provider_id)
		SELECT booking_id,5,now()+interval '30 seconds','{}',$2,CASE WHEN $2='accepted' THEN $3::uuid END
		FROM commerce_missions WHERE id=$1`, f.missionID, broadcastStatus, f.providerA); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestCommerceSearchExpiryGivesUpUnassignedMission(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	f := searchingMission(t, pool, "no_provider_found")
	repo := commercemission.NewRepository(pool)
	now := time.Now().UTC()

	if err := repo.SetSearchDeadline(ctx, f.missionID, now.Add(-time.Second)); err != nil {
		t.Fatal(err)
	}
	// A later stamp never moves an existing deadline.
	if err := repo.SetSearchDeadline(ctx, f.missionID, now.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	var deadline time.Time
	if err := pool.QueryRow(ctx, `SELECT search_deadline_at FROM commerce_missions WHERE id=$1`, f.missionID).Scan(&deadline); err != nil {
		t.Fatal(err)
	}
	if deadline.After(now) {
		t.Fatalf("deadline was overwritten: %v", deadline)
	}

	if err := repo.MarkSearchExpired(ctx, f.missionID, f.missionRef, commercemission.ReasonNoProviderFound, now); err != nil {
		t.Fatal(err)
	}
	// Replaying the expiry is harmless.
	if err := repo.MarkSearchExpired(ctx, f.missionID, f.missionRef, commercemission.ReasonNoProviderFound, now); err != nil {
		t.Fatal(err)
	}
	var state, reason string
	var cleared bool
	if err := pool.QueryRow(ctx, `SELECT runtime_state,reason_code,search_deadline_at IS NULL FROM commerce_missions WHERE id=$1`, f.missionID).
		Scan(&state, &reason, &cleared); err != nil {
		t.Fatal(err)
	}
	if state != "EXHAUSTED" || reason != commercemission.ReasonNoProviderFound || !cleared {
		t.Fatalf("state=%s reason=%s cleared=%v", state, reason, cleared)
	}
}

func TestCommerceSearchExpiryNeverOverridesAcceptedRider(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	f := searchingMission(t, pool, "accepted")

	if err := commercemission.NewRepository(pool).MarkSearchExpired(ctx, f.missionID, f.missionRef, commercemission.ReasonNoProviderFound, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	var state string
	if err := pool.QueryRow(ctx, `SELECT runtime_state FROM commerce_missions WHERE id=$1`, f.missionID).Scan(&state); err != nil {
		t.Fatal(err)
	}
	if state != "SEARCHING" {
		t.Fatalf("a mission whose rider accepted was given up: state=%s", state)
	}
}

func TestCommerceSearchDeadlineMigrationRollbackReapply(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	for _, file := range []string{"000079_commerce_search_deadline.down.sql", "000079_commerce_search_deadline.up.sql"} {
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = pool.Exec(ctx, string(raw)); err != nil {
			t.Fatalf("%s: %v", file, err)
		}
	}
	var columns int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM information_schema.columns
		WHERE table_name='commerce_missions' AND column_name IN ('search_deadline_at','ever_assigned')
		AND table_schema=current_schema()`).Scan(&columns); err != nil {
		t.Fatal(err)
	}
	if columns != 2 {
		t.Fatalf("columns after reapply = %d", columns)
	}
}

func TestNoRiderReportReadsMissionOutcomes(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	f := searchingMission(t, pool, "no_provider_found")
	if _, err := pool.Exec(ctx, `UPDATE commerce_mission_stops SET location_snapshot='{"latitude":6.6018,"longitude":3.3515}' WHERE commerce_mission_id=$1`, f.missionID); err != nil {
		t.Fatal(err)
	}
	if err := commercemission.NewRepository(pool).MarkSearchExpired(ctx, f.missionID, f.missionRef, commercemission.ReasonNoProviderFound, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}

	handler := commercemission.NewNoRiderReportHandler(commercemission.NewRepository(pool), time.UTC)
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/report", handler.Report)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/report", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body)
	}
	var body struct {
		Data commercemission.NoRiderReport `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body.Data.Missions != 1 || body.Data.NoRider != 1 || len(body.Data.Cells) != 1 || body.Data.Cells[0].Area != string(geo.Encode(geo.Point{Lat: 6.6018, Lng: 3.3515}, 5)) {
		t.Fatalf("report = %+v", body.Data)
	}
}
