package respond

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/concurrency"
	"cosmicforge/logistics/shared/go/apperrors"
)

func writeError(t *testing.T, err error) (int, ErrorBody) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = httptest.NewRequest(http.MethodGet, "/", nil)
	Error(c, err)
	var env struct {
		Error ErrorBody `json:"error"`
	}
	if e := json.Unmarshal(w.Body.Bytes(), &env); e != nil {
		t.Fatal(e)
	}
	return w.Code, env.Error
}

func TestSection63OnCarriesCatalogueCodeAndReason(t *testing.T) {
	UseSection63ErrorCodes(true)
	t.Cleanup(func() { UseSection63ErrorCodes(false) })

	status, body := writeError(t, apperrors.NotFound("Order not found.", nil))
	if status != 404 || body.Code != "resource_not_found" || body.Reason != "not_found" {
		t.Fatalf("got %d %s reason=%s", status, body.Code, body.Reason)
	}
	status, body = writeError(t, apperrors.New(409, "vehicle_not_eligible", "x", nil))
	if status != 422 || body.Code != "asset_not_eligible" || body.Reason != "vehicle_not_eligible" {
		t.Fatalf("got %d %s reason=%s", status, body.Code, body.Reason)
	}
	status, body = writeError(t, concurrency.ErrVersionMismatch)
	if status != 409 || body.Code != "version_conflict" || body.Reason != "" {
		t.Fatalf("version mismatch: got %d %s reason=%s", status, body.Code, body.Reason)
	}
}

func TestSection63OffKeepsDomainCodes(t *testing.T) {
	UseSection63ErrorCodes(false)
	status, body := writeError(t, apperrors.NotFound("Order not found.", nil))
	if status != 404 || body.Code != "not_found" || body.Reason != "" {
		t.Fatalf("got %d %s reason=%s", status, body.Code, body.Reason)
	}
}
