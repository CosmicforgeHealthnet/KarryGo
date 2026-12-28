package bookinghttp

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	bookingusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/usecases"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/customerstanding/standingtest"
	"cosmicforge/logistics/shared/go/httpx"
)

// TestCreateBookingRouteRejectsKeyWithoutIdempotentStore proves the handler
// forwards the Idempotency-Key header: with no repository capable of keyed
// creates the request fails closed instead of creating an unprotected booking.
func TestCreateBookingRouteRejectsKeyWithoutIdempotentStore(t *testing.T) {
	srv := standingtest.New(t, "driver-hauling-service")
	svc := bookingusecases.NewBookingService(bookingusecases.Options{CustomerStanding: srv.Gate(300 * time.Millisecond)})
	signer := sharedauth.NewTokenSigner([]byte("hauling-customer-test-secret"))
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	group := engine.Group("/api/v1/hauling/customer")
	group.Use(sharedauth.BearerMiddleware(signer, "customer", "customer"))
	group.POST("/bookings", NewBookingHandler(svc, nil, nil).CreateBooking)

	token, err := signer.Sign(sharedauth.Claims{Subject: uuid.NewString(), Role: "customer", Service: "customer",
		SessionID: uuid.NewString(), ExpiresAt: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	body := `{"pickup_address":"A","pickup_lat":6.5,"pickup_lng":3.3,"dropoff_address":"B","dropoff_lat":6.6,"dropoff_lng":3.4,"cargo_weight_kg":100,"payment_method":"wallet"}`
	req := httptest.NewRequest(http.MethodPost, "/api/v1/hauling/customer/bookings", strings.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", "k-1")
	rec := httptest.NewRecorder()
	engine.ServeHTTP(rec, req)
	var out struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	if rec.Code != http.StatusServiceUnavailable || out.Error.Code != "service_unavailable" {
		t.Fatalf("got %d %s", rec.Code, out.Error.Code)
	}
	if srv.Calls() != 0 {
		t.Fatalf("standing called %d times before key handling", srv.Calls())
	}
}
