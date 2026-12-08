package booking

import (
	"context"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/profile"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type avatarProfiles struct{}

func (avatarProfiles) GetPublicProfile(context.Context, string) (profile.PublicProfile, error) {
	ref := "local-private://test-avatar"
	return profile.PublicProfile{ProfilePhotoURL: &ref}, nil
}

type avatarFiles struct{ calls int }

func (a *avatarFiles) OpenAvatar(owner, ref string) (io.ReadCloser, string, error) {
	a.calls++
	return io.NopCloser(strings.NewReader("test-image")), "image/png", nil
}
func TestCustomerAvatarRequiresActiveOwnedBooking(t *testing.T) {
	h := newContactHarness(t)
	files := &avatarFiles{}
	service := NewService(h.repo, nil, nil, nil, nil, &noopEvents{}, 10)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	RegisterRoutes(engine, h.signer, NewHandler(service, avatarProfiles{}).WithRiderAvatars(files))
	booking := h.booking(testCustomer, "en_route_pickup")
	for _, tc := range []struct {
		customer string
		want     int
	}{{testCustomer, 200}, {"22222222-2222-2222-2222-222222222222", 404}, {"", 401}} {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/customer/dispatch/bookings/"+booking+"/rider-avatar", nil)
		if tc.customer != "" {
			token, _ := h.signer.Sign(sharedauth.Claims{Subject: tc.customer, Role: "customer", Service: "customer", SessionID: uuid.NewString(), ExpiresAt: time.Now().Add(time.Hour).Unix()})
			req.Header.Set("Authorization", "Bearer "+token)
		}
		rec := httptest.NewRecorder()
		engine.ServeHTTP(rec, req)
		if rec.Code != tc.want {
			t.Fatalf("got %d want %d: %s", rec.Code, tc.want, rec.Body.String())
		}
		if tc.want == 200 && (rec.Body.String() != "test-image" || rec.Header().Get("Cache-Control") != "private, no-store") {
			t.Fatal("avatar response invalid")
		}
	}
	if files.calls != 1 {
		t.Fatal("foreign caller reached avatar storage")
	}
	h.repo.tripState[booking] = "completed"
	req := httptest.NewRequest(http.MethodGet, "/api/v1/customer/dispatch/bookings/"+booking+"/rider-avatar", nil)
	token, _ := h.signer.Sign(sharedauth.Claims{Subject: testCustomer, Role: "customer", Service: "customer", SessionID: uuid.NewString(), ExpiresAt: time.Now().Add(time.Hour).Unix()})
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	engine.ServeHTTP(rec, req)
	if rec.Code != 409 || files.calls != 1 {
		t.Fatal("completed booking disclosed avatar")
	}
}
