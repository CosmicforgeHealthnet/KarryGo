package bookinghttp

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

// TrackTokenTTL bounds how long a minted live-track token can open a socket.
// It gates only the handshake; an already-open socket is not cut off.
const TrackTokenTTL = 5 * time.Minute

var errInvalidTrackToken = errors.New("invalid track token")

// TrackTokens mints and verifies booking-scoped live-track tokens of the form
// base64url(payload) "." base64url(HMAC-SHA256(payload)).
type TrackTokens struct {
	secret []byte
	ttl    time.Duration
	now    func() time.Time
}

type trackClaims struct {
	BookingID  string `json:"b"`
	CustomerID string `json:"c"`
	ExpiresAt  int64  `json:"e"`
}

func NewTrackTokens(secret []byte, ttl time.Duration) *TrackTokens {
	return &TrackTokens{secret: secret, ttl: ttl, now: time.Now}
}

func (t *TrackTokens) Issue(bookingID, customerID string) (string, time.Time, error) {
	if len(t.secret) == 0 {
		return "", time.Time{}, errors.New("track token secret is not configured")
	}
	expiresAt := t.now().Add(t.ttl).UTC().Truncate(time.Second)
	payload, err := json.Marshal(trackClaims{BookingID: bookingID, CustomerID: customerID, ExpiresAt: expiresAt.Unix()})
	if err != nil {
		return "", time.Time{}, err
	}
	enc := base64.RawURLEncoding
	return enc.EncodeToString(payload) + "." + enc.EncodeToString(t.sign(payload)), expiresAt, nil
}

// Verify returns the customer a token was minted for, provided it is
// authentic, unexpired and scoped to bookingID.
func (t *TrackTokens) Verify(token, bookingID string) (string, error) {
	if len(t.secret) == 0 {
		return "", errInvalidTrackToken
	}
	encPayload, encSig, found := strings.Cut(token, ".")
	if !found {
		return "", errInvalidTrackToken
	}
	enc := base64.RawURLEncoding
	payload, err := enc.DecodeString(encPayload)
	if err != nil {
		return "", errInvalidTrackToken
	}
	sig, err := enc.DecodeString(encSig)
	if err != nil || !hmac.Equal(sig, t.sign(payload)) {
		return "", errInvalidTrackToken
	}
	var claims trackClaims
	if err := json.Unmarshal(payload, &claims); err != nil {
		return "", errInvalidTrackToken
	}
	if claims.BookingID != bookingID || claims.CustomerID == "" || t.now().Unix() >= claims.ExpiresAt {
		return "", errInvalidTrackToken
	}
	return claims.CustomerID, nil
}

func (t *TrackTokens) sign(payload []byte) []byte {
	mac := hmac.New(sha256.New, t.secret)
	mac.Write([]byte("hauling-track-token-v1:"))
	mac.Write(payload)
	return mac.Sum(nil)
}
