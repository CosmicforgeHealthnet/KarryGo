package supporthttp

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/support-dispute-service/internal/database"
	supportclients "cosmicforge/logistics/services/support-dispute-service/internal/features/support/clients"
	supportmodels "cosmicforge/logistics/services/support-dispute-service/internal/features/support/models"
	supportrepositories "cosmicforge/logistics/services/support-dispute-service/internal/features/support/repositories"
	supportusecases "cosmicforge/logistics/services/support-dispute-service/internal/features/support/usecases"
	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// TestOrganizationCaseChangesAreRelayedToFleet covers gap 60-2: an
// organization case change commits a support.case.changed row in the same
// transaction, and the relay delivers it to Fleet's support-event route with
// the organization header and a valid service signature. A case without an
// organization produces nothing.
func TestOrganizationCaseChangesAreRelayedToFleet(t *testing.T) {
	dsn := os.Getenv("SUPPORT_DISPUTE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("SUPPORT_DISPUTE_TEST_DATABASE_URL is required")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	previous, _ := os.Getwd()
	if err = os.Chdir(filepath.Join("..", "..", "..", "..")); err != nil {
		t.Fatal(err)
	}
	err = database.ApplyMigrations(ctx, pool)
	_ = os.Chdir(previous)
	if err != nil {
		t.Fatal(err)
	}
	// Other tests share this database; only this test's rows are relayed.
	if _, err = pool.Exec(ctx, `UPDATE support_fleet_case_outbox SET status='PUBLISHED' WHERE status='PENDING'`); err != nil {
		t.Fatal(err)
	}

	service := supportusecases.NewSupportService(supportrepositories.NewPostgresSupportRepository(pool), supportusecases.Options{})
	org := "org_" + uuid.NewString()
	complaint, err := service.CreateOrganizationCase(ctx, supportusecases.OrganizationCaseInput{OrganizationReference: org,
		IdempotencyKey: uuid.NewString(), CaseType: "general", Priority: "high", Subject: "Damaged cargo", Description: "secret detail"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM complaints WHERE id=$1`, complaint.ID) })
	if _, err = service.UpdateStatus(ctx, supportusecases.UpdateComplaintStatusInput{ComplaintID: complaint.ID,
		Status: supportmodels.ComplaintStatusUnderReview, ActorID: "admin_1"}); err != nil {
		t.Fatal(err)
	}
	var rows int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM support_fleet_case_outbox WHERE aggregate_id=$1`, complaint.ID).Scan(&rows); err != nil || rows != 2 {
		t.Fatalf("outbox rows for create+update = %d err=%v", rows, err)
	}

	secret := []byte("support-to-fleet")
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{"support-dispute-service": secret}, 5*time.Minute)
	var mu sync.Mutex
	var bodies []map[string]any
	fleet := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != supportclients.FleetSupportEventsPath {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		if caller, err := verifier.VerifyRequest(r); err != nil || caller != "support-dispute-service" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if r.Header.Get("X-Organization-ID") != org {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		mu.Lock()
		bodies = append(bodies, body)
		mu.Unlock()
		w.WriteHeader(http.StatusAccepted)
	}))
	defer fleet.Close()
	store, err := outbox.NewStore(pool, "support_fleet_case_outbox")
	if err != nil {
		t.Fatal(err)
	}
	publisher, err := supportclients.NewFleetCaseEventPublisher(fleet.URL, secret, 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	if err = outbox.NewWorker(store, publisher, outbox.WorkerConfig{Owner: "test"}).RunPass(ctx); err != nil {
		t.Fatal(err)
	}
	if len(bodies) != 2 {
		t.Fatalf("delivered %d events, want 2", len(bodies))
	}
	last := bodies[len(bodies)-1]
	for _, b := range bodies {
		if b["status"] == "UNDER_REVIEW" {
			last = b
		}
	}
	if last["caseId"] != complaint.ID || last["status"] != "UNDER_REVIEW" || last["eventType"] != "support.case.changed" {
		t.Fatalf("unexpected body %v", last)
	}
	if _, leaked := last["description"]; leaked {
		t.Fatal("description must not leave support")
	}
	var pending int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM support_fleet_case_outbox WHERE aggregate_id=$1 AND status<>'PUBLISHED'`, complaint.ID).Scan(&pending); err != nil || pending != 0 {
		t.Fatalf("undelivered rows=%d err=%v", pending, err)
	}

	plain, err := service.CreateComplaint(ctx, supportusecases.CreateComplaintInput{ComplainantType: supportmodels.ComplainantCustomer,
		ComplainantID: uuid.NewString(), ServiceType: supportmodels.ServiceTypeHauling, Subject: "No org", Description: "x"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM complaints WHERE id=$1`, plain.ID) })
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM support_fleet_case_outbox WHERE aggregate_id=$1`, plain.ID).Scan(&rows); err != nil || rows != 0 {
		t.Fatalf("a case without an organization must not be relayed, rows=%d", rows)
	}
}
