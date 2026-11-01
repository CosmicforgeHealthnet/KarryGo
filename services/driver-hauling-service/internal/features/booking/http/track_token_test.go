package bookinghttp

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/httpx"
)

func TestTrackTokenRoundTrip(t *testing.T) {
	tokens := NewTrackTokens([]byte("secret"), TrackTokenTTL)
	token, expiresAt, err := tokens.Issue("b1", "c1")
	if err != nil {
		t.Fatal(err)
	}
	if time.Until(expiresAt) > TrackTokenTTL || time.Until(expiresAt) <= 0 {
		t.Fatalf("expires_at %v out of range", expiresAt)
	}
	customer, err := tokens.Verify(token, "b1")
	if err != nil || customer != "c1" {
		t.Fatalf("got %q %v", customer, err)
	}
}

func TestTrackTokenRejections(t *testing.T) {
	now := time.Now()
	tokens := NewTrackTokens([]byte("secret"), TrackTokenTTL)
	tokens.now = func() time.Time { return now }
	token, _, _ := tokens.Issue("b1", "c1")

	if _, err := tokens.Verify(token, "b2"); err == nil {
		t.Fatal("token accepted for a different booking")
	}
	if _, err := NewTrackTokens([]byte("other"), TrackTokenTTL).Verify(token, "b1"); err == nil {
		t.Fatal("token accepted under a different secret")
	}
	if _, err := tokens.Verify(token[:len(token)-2]+"xx", "b1"); err == nil {
		t.Fatal("tampered token accepted")
	}
	if _, err := tokens.Verify("not-a-token", "b1"); err == nil {
		t.Fatal("garbage accepted")
	}
	tokens.now = func() time.Time { return now.Add(TrackTokenTTL + time.Second) }
	if _, err := tokens.Verify(token, "b1"); err == nil {
		t.Fatal("expired token accepted")
	}
}

// The socket refuses a bad token before touching the booking service (which
// is nil here, so reaching it would panic).
func TestStreamBookingTrackRequiresTrackToken(t *testing.T) {
	tokens := NewTrackTokens([]byte("secret"), TrackTokenTTL)
	h := NewTrackHandler(nil, tokens, nil)
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	engine.GET("/customer/bookings/:id/track", h.StreamBookingTrack)

	other, _, _ := tokens.Issue("b2", "c1")
	for _, query := range []string{"", "?token=garbage", "?token=" + other} {
		rec := httptest.NewRecorder()
		engine.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/customer/bookings/b1/track"+query, nil))
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("query %q: got %d, want 401", query, rec.Code)
		}
	}
}
