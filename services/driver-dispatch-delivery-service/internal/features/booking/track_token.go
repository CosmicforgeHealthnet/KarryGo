package booking

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

// TrackTokenTTL bounds how long a live-track ticket stays usable. It only has
// to survive the gap between issuing it and opening the websocket.
const TrackTokenTTL = 5 * time.Minute

var errInvalidTrackToken = errors.New("invalid track token")

// TrackTokenSigner issues and verifies short-lived tickets that authorise one
// customer to open the live-track socket for one booking. They exist so the
// websocket URL never carries the customer's full access token, which would
// otherwise end up in proxy and server logs.
type TrackTokenSigner struct {
	secret []byte
	ttl    time.Duration
	now    func() time.Time
}

func NewTrackTokenSigner(secret []byte) *TrackTokenSigner {
	return &TrackTokenSigner{secret: secret, ttl: TrackTokenTTL, now: time.Now}
}

type trackTokenClaims struct {
	CustomerID string `json:"c"`
	BookingID  string `json:"b"`
	ExpiresAt  int64  `json:"e"`
}

// TrackToken is the wire shape returned by POST /bookings/:id/track-token.
type TrackToken struct {
	Token     string    `json:"token"`
	ExpiresAt time.Time `json:"expires_at"`
}

func (s *TrackTokenSigner) Issue(customerID, bookingID string) (TrackToken, error) {
	expires := s.now().UTC().Add(s.ttl).Truncate(time.Second)
	payload, err := json.Marshal(trackTokenClaims{CustomerID: customerID, BookingID: bookingID, ExpiresAt: expires.Unix()})
	if err != nil {
		return TrackToken{}, err
	}
	body := base64.RawURLEncoding.EncodeToString(payload)
	return TrackToken{Token: body + "." + s.sign(body), ExpiresAt: expires}, nil
}

// Verify returns the customer the ticket was issued to, provided it is
// authentic, unexpired and bound to bookingID.
func (s *TrackTokenSigner) Verify(token, bookingID string) (string, error) {
	body, signature, ok := strings.Cut(token, ".")
	if !ok || !hmac.Equal([]byte(signature), []byte(s.sign(body))) {
		return "", errInvalidTrackToken
	}
	payload, err := base64.RawURLEncoding.DecodeString(body)
	if err != nil {
		return "", errInvalidTrackToken
	}
	var claims trackTokenClaims
	if err := json.Unmarshal(payload, &claims); err != nil || claims.CustomerID == "" {
		return "", errInvalidTrackToken
	}
	if claims.BookingID != bookingID || s.now().Unix() >= claims.ExpiresAt {
		return "", errInvalidTrackToken
	}
	return claims.CustomerID, nil
}

func (s *TrackTokenSigner) sign(body string) string {
	mac := hmac.New(sha256.New, s.secret)
	mac.Write([]byte("dispatch-track-v1:" + body))
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}
