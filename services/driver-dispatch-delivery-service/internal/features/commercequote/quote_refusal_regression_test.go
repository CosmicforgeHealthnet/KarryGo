package commercequote

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/httpx"
	"github.com/gin-gonic/gin"
)

type jsonRequiredQuoteStore struct{ multiStopStoreFake }

func (s *jsonRequiredQuoteStore) UpsertMultiStop(ctx context.Context, record MultiStopRecord) (MultiStopRecord, error) {
	if !json.Valid(record.RequestSnapshot) || !json.Valid(record.RouteSnapshot) {
		return MultiStopRecord{}, errors.New("quote snapshots must be non-null JSON")
	}
	return s.multiStopStoreFake.UpsertMultiStop(ctx, record)
}

func TestEarlyApprovedQuoteRefusalPersistsWithoutRouteEvidence(t *testing.T) {
	now := time.Now().UTC()
	binding, reader := approvedFixture(now)
	stored := reader.records[dispatchcommerce.SignatureCaller+":dq_checkout"]
	stored.ExpiresAt = now.Add(-time.Minute)
	reader.records[dispatchcommerce.SignatureCaller+":dq_checkout"] = stored
	request := validMultiStopQuote(now)
	request.ApprovedQuote = &binding
	store := &jsonRequiredQuoteStore{}
	service := NewMultiStop(MultiStopOptions{Store: store, Approved: reader, Routes: &routePlannerFake{}, Now: func() time.Time { return now }})
	result, err := service.Quote(t.Context(), dispatchcommerce.SignatureCaller, request)
	if err != nil {
		t.Fatalf("explicit refusal became persistence failure: %v", err)
	}
	if result.Serviceable || result.ReasonCode != ReasonApprovedQuoteExpired {
		t.Fatalf("wrong authoritative refusal: %+v", result)
	}
	if len(store.records) != 1 {
		t.Fatal("refusal was not durably submitted")
	}
}

func TestMultiStopHTTPReportsAuthorityOutageAsRetryable(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(httpx.ErrorHandler())
	handler := NewMultiStopHandler(NewMultiStop(MultiStopOptions{}))
	router.POST("/quote", func(c *gin.Context) { c.Set("service_name", dispatchcommerce.SignatureCaller); handler.quote(c) })
	body, err := json.Marshal(validMultiStopQuote(time.Now().UTC()))
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/quote", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, req)
	if response.Code != http.StatusServiceUnavailable {
		t.Fatalf("outage misreported as invalid client request: HTTP %d", response.Code)
	}
}
