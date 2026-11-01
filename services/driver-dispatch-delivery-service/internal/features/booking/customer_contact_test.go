package booking

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/profile"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

const contactRider = "33333333-3333-3333-3333-333333333333"

type fakeRiders struct{}

func (fakeRiders) GetPublicProfile(context.Context, string) (profile.PublicProfile, error) {
	return profile.PublicProfile{}, nil
}

func (fakeRiders) GetRiderContact(_ context.Context, providerID string) (profile.RiderContact, error) {
	return profile.RiderContact{Name: "Emeka Dispatch", Phone: "+2348077770001"}, nil
}

type contactHarness struct {
	repo    *fakeRepo
	engine  *gin.Engine
	signer  *sharedauth.TokenSigner
	tracker *TrackTokenSigner
}

func newContactHarness(t *testing.T) *contactHarness {
	t.Helper()
	gin.SetMode(gin.TestMode)
	repo := newFakeRepo()
	service := NewService(repo, nil, nil, nil, nil, &noopEvents{}, 10)
	signer := sharedauth.NewTokenSigner([]byte("dispatch-customer-test-secret"))
	tracker := NewTrackTokenSigner([]byte("dispatch-track-test-secret"))
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	RegisterRoutes(engine, signer, NewHandler(service, fakeRiders{}).WithTrackTokens(tracker))
	return &contactHarness{repo: repo, engine: engine, signer: signer, tracker: tracker}
}

func (h *contactHarness) booking(owner, tripStatus string) string {
	id := uuid.NewString()
	h.repo.bookings[id] = &Booking{ID: id, CustomerID: owner, Status: StatusAccepted}
	if tripStatus != "" {
		h.repo.tripID[id] = uuid.NewString()
		h.repo.tripState[id] = tripStatus
		h.repo.tripProv[id] = contactRider
	}
	return id
}

func (h *contactHarness) call(t *testing.T, method, path, customer string) (int, map[string]any) {
	t.Helper()
	token, err := h.signer.Sign(sharedauth.Claims{Subject: customer, Role: "customer", Service: "customer",
		SessionID: uuid.NewString(), ExpiresAt: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(method, path, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	h.engine.ServeHTTP(rec, req)
	var body map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	return rec.Code, body
}

func TestRiderContactOnlyForOwnerDuringActiveTrip(t *testing.T) {
	h := newContactHarness(t)
	active := h.booking(testCustomer, "en_route_pickup")

	code, body := h.call(t, http.MethodGet, "/api/v1/customer/dispatch/bookings/"+active+"/rider-contact", testCustomer)
	if code != http.StatusOK {
		t.Fatalf("owner on active trip: got %d %v", code, body)
	}
	data := body["data"].(map[string]any)
	if data["name"] != "Emeka Dispatch" || data["phone"] != "+2348077770001" {
		t.Fatalf("unexpected contact %v", data)
	}

	if code, _ := h.call(t, http.MethodGet, "/api/v1/customer/dispatch/bookings/"+active+"/rider-contact", "22222222-2222-2222-2222-222222222222"); code != http.StatusNotFound {
		t.Fatalf("foreign customer must get 404, got %d", code)
	}

	for _, status := range []string{"", "proof_submitted", "completed", "cancelled"} {
		id := h.booking(testCustomer, status)
		code, body := h.call(t, http.MethodGet, "/api/v1/customer/dispatch/bookings/"+id+"/rider-contact", testCustomer)
		if code != http.StatusConflict || strings.Contains(string(mustJSON(body)), "+234") {
			t.Fatalf("trip %q: phone must be withheld, got %d %v", status, code, body)
		}
	}
}

func TestBookingViewSerializesPickupVerifiedAtAndHidesDeliveryCode(t *testing.T) {
	expires := time.Now()
	state := DerivedState{Booking: Booking{ID: "b"}, DeliveryCode: "123456", DeliveryCodeExpiresAt: &expires}
	raw := string(mustJSON(state.View()))
	if !strings.Contains(raw, `"pickup_verified_at":null`) {
		t.Fatalf("unverified booking must carry pickup_verified_at:null, got %s", raw)
	}
	if strings.Contains(raw, "123456") || strings.Contains(raw, "delivery_code") {
		t.Fatalf("delivery code leaked: %s", raw)
	}

	verified := time.Date(2026, 10, 31, 9, 30, 0, 0, time.UTC)
	state.PickupVerifiedAt = &verified
	if raw := string(mustJSON(state.View())); !strings.Contains(raw, `"pickup_verified_at":"2026-10-31T09:30:00Z"`) {
		t.Fatalf("verified booking must carry RFC3339 timestamp, got %s", raw)
	}
}

func TestTrackTokenIssueAndVerify(t *testing.T) {
	h := newContactHarness(t)
	active := h.booking(testCustomer, "in_progress")

	code, body := h.call(t, http.MethodPost, "/api/v1/customer/dispatch/bookings/"+active+"/track-token", testCustomer)
	if code != http.StatusCreated {
		t.Fatalf("issue: got %d %v", code, body)
	}
	token := body["data"].(map[string]any)["token"].(string)
	if customer, err := h.tracker.Verify(token, active); err != nil || customer != testCustomer {
		t.Fatalf("issued token must verify for its booking: %v %q", err, customer)
	}
	if _, err := h.tracker.Verify(token, uuid.NewString()); err == nil {
		t.Fatal("token must not verify for another booking")
	}
	if _, err := h.tracker.Verify(token+"x", active); err == nil {
		t.Fatal("tampered token must not verify")
	}

	h.tracker.now = func() time.Time { return time.Now().Add(TrackTokenTTL + time.Second) }
	if _, err := h.tracker.Verify(token, active); err == nil {
		t.Fatal("expired token must not verify")
	}

	if code, _ := h.call(t, http.MethodPost, "/api/v1/customer/dispatch/bookings/"+active+"/track-token", "22222222-2222-2222-2222-222222222222"); code != http.StatusNotFound {
		t.Fatalf("foreign customer must get 404, got %d", code)
	}
	ended := h.booking(testCustomer, "completed")
	if code, _ := h.call(t, http.MethodPost, "/api/v1/customer/dispatch/bookings/"+ended+"/track-token", testCustomer); code != http.StatusNotFound {
		t.Fatalf("inactive trip must not get a track token, got %d", code)
	}
}

func TestTrackSocketRejectsTicketForAnotherBooking(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tracker := NewTrackTokenSigner([]byte("dispatch-track-test-secret"))
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	RegisterTrackRoute(engine, NewTrackHandler(NewService(newFakeRepo(), nil, nil, nil, nil, &noopEvents{}, 10), nil, tracker, nil))

	ticket, _ := tracker.Issue(testCustomer, uuid.NewString())
	req := httptest.NewRequest(http.MethodGet, "/api/v1/customer/dispatch/bookings/"+uuid.NewString()+"/track?track_token="+ticket.Token, nil)
	rec := httptest.NewRecorder()
	engine.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("ticket for another booking must be refused, got %d", rec.Code)
	}
}

func mustJSON(v any) []byte {
	raw, _ := json.Marshal(v)
	return raw
}
