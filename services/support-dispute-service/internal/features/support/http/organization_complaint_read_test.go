package supporthttp

import (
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

	"cosmicforge/logistics/services/support-dispute-service/internal/database"
	supportrepositories "cosmicforge/logistics/services/support-dispute-service/internal/features/support/repositories"
	supportusecases "cosmicforge/logistics/services/support-dispute-service/internal/features/support/usecases"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// TestFleetReadsOnlyItsOwnOrganizationComplaint covers gap 60-4 against
// PostgreSQL: Fleet reads GET /admin/complaints/:id only when enabled and only
// for a complaint carrying its X-Organization-ID, in a minimized view.
func TestFleetReadsOnlyItsOwnOrganizationComplaint(t *testing.T) {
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
	service := supportusecases.NewSupportService(supportrepositories.NewPostgresSupportRepository(pool), supportusecases.Options{})
	org := "org_" + uuid.NewString()
	complaint, err := service.CreateOrganizationCase(ctx, supportusecases.OrganizationCaseInput{OrganizationReference: org,
		IdempotencyKey: uuid.NewString(), CaseType: "general", Priority: "normal", Subject: "Late pickup", Description: "Driver arrived late"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM complaints WHERE id=$1`, complaint.ID) })

	secrets := serviceauth.Secrets{"fleet-partner-service": []byte("fleet"), "admin-backoffice-service": []byte("admin"), "vendor-service": []byte("vendor")}
	router := func(enabled bool) *gin.Engine {
		gin.SetMode(gin.TestMode)
		r := gin.New()
		r.Use(httpx.ErrorHandler())
		RegisterRoutes(r.Group("/api/v1/support-disputes"), service, []byte("customer"), nil, secrets, WithFleetComplaintRead(enabled))
		return r
	}
	get := func(r *gin.Engine, caller string, org string) (int, map[string]any) {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/support-disputes/admin/complaints/"+complaint.ID, nil)
		if org != "" {
			req.Header.Set("X-Organization-ID", org)
		}
		if err := serviceauth.SignRequest(req, caller, secrets[caller], nil, time.Now()); err != nil {
			t.Fatal(err)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}

	if code, _ := get(router(false), "fleet-partner-service", org); code != http.StatusForbidden {
		t.Fatalf("disabled: Fleet must still be refused, got %d", code)
	}
	enabled := router(true)
	code, out := get(enabled, "fleet-partner-service", org)
	if code != http.StatusOK {
		t.Fatalf("own organization: %d %v", code, out)
	}
	data, _ := out["data"].(map[string]any)
	if data["id"] != complaint.ID || data["organization_reference"] != org {
		t.Fatalf("unexpected body %v", out)
	}
	if _, leaked := data["description"]; leaked {
		t.Fatal("the organization view must not carry the description")
	}
	if code, out := get(enabled, "fleet-partner-service", "org_other"); code != http.StatusNotFound {
		t.Fatalf("another organization must see not found, got %d %v", code, out)
	}
	if code, _ := get(enabled, "fleet-partner-service", ""); code != http.StatusBadRequest {
		t.Fatalf("missing organization header, got %d", code)
	}
	if code, _ := get(enabled, "admin-backoffice-service", ""); code != http.StatusOK {
		t.Fatalf("admin read unchanged, got %d", code)
	}
	if code, _ := get(enabled, "vendor-service", org); code != http.StatusForbidden {
		t.Fatalf("other callers refused, got %d", code)
	}
}
