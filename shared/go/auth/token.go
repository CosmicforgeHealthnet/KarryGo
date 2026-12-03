package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

const (
	TokenTypeAccess  = "access"
	TokenTypeRefresh = "refresh"
)

var (
	ErrInvalidToken = errors.New("invalid token")
	ErrExpiredToken = errors.New("expired token")
)

type Claims struct {
	Subject   string `json:"sub"`
	Role      string `json:"role"`
	Service   string `json:"service"`
	SessionID string `json:"session_id"`
	Type      string `json:"typ"`
	IssuedAt  int64  `json:"iat"`
	ExpiresAt int64  `json:"exp"`
	// Issuer, Audience and NotBefore are optional registered claims. They are
	// omitted from the token when empty/zero, so services that never set them
	// produce byte-identical tokens to before. NotBefore is enforced whenever
	// it is present; Issuer and Audience are enforced only by a signer
	// configured with WithIssuerAudience.
	Issuer    string `json:"iss,omitempty"`
	Audience  string `json:"aud,omitempty"`
	NotBefore int64  `json:"nbf,omitempty"`
}

// signingAlgorithm is the only JOSE algorithm this package signs or accepts.
const signingAlgorithm = "HS256"

type TokenSigner struct {
	secret   []byte
	now      func() time.Time
	issuer   string
	audience string
}

func NewTokenSigner(secret []byte) *TokenSigner {
	return &TokenSigner{
		secret: secret,
		now:    time.Now,
	}
}

func (s *TokenSigner) Sign(claims Claims) (string, error) {
	if len(s.secret) == 0 {
		return "", fmt.Errorf("token secret is required")
	}
	if claims.Subject == "" || claims.Role == "" || claims.Service == "" || claims.SessionID == "" {
		return "", fmt.Errorf("subject, role, service, and session id are required")
	}
	if claims.Type == "" {
		claims.Type = TokenTypeAccess
	}
	if claims.IssuedAt == 0 {
		claims.IssuedAt = s.now().Unix()
	}
	if claims.ExpiresAt == 0 {
		return "", fmt.Errorf("token expiry is required")
	}
	if claims.Issuer == "" {
		claims.Issuer = s.issuer
	}
	if claims.Audience == "" {
		claims.Audience = s.audience
	}

	header := map[string]string{"alg": signingAlgorithm, "typ": "JWT"}
	headerJSON, err := json.Marshal(header)
	if err != nil {
		return "", err
	}
	claimsJSON, err := json.Marshal(claims)
	if err != nil {
		return "", err
	}

	unsigned := encodeSegment(headerJSON) + "." + encodeSegment(claimsJSON)
	signature := signSegment(s.secret, unsigned)
	return unsigned + "." + signature, nil
}

func (s *TokenSigner) Verify(token string) (Claims, error) {
	var claims Claims
	if len(s.secret) == 0 {
		return claims, fmt.Errorf("token secret is required")
	}

	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return claims, ErrInvalidToken
	}

	if !acceptableHeader(parts[0]) {
		return claims, ErrInvalidToken
	}

	unsigned := parts[0] + "." + parts[1]
	expected := signSegment(s.secret, unsigned)
	if !hmac.Equal([]byte(expected), []byte(parts[2])) {
		return claims, ErrInvalidToken
	}

	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return claims, ErrInvalidToken
	}
	if err := json.Unmarshal(payload, &claims); err != nil {
		return claims, ErrInvalidToken
	}
	now := s.now().Unix()
	if claims.ExpiresAt <= now {
		return claims, ErrExpiredToken
	}
	if claims.NotBefore != 0 && claims.NotBefore > now {
		return claims, ErrInvalidToken
	}
	if s.issuer != "" && claims.Issuer != s.issuer {
		return claims, ErrInvalidToken
	}
	if s.audience != "" && claims.Audience != s.audience {
		return claims, ErrInvalidToken
	}

	return claims, nil
}

func (s *TokenSigner) WithClock(now func() time.Time) *TokenSigner {
	s.now = now
	return s
}

// WithIssuerAudience makes the signer stamp iss/aud on every token it signs
// and require exactly those values on every token it verifies. An empty
// argument leaves that claim unchecked, so a signer built without this call
// behaves exactly as before.
func (s *TokenSigner) WithIssuerAudience(issuer, audience string) *TokenSigner {
	s.issuer = issuer
	s.audience = audience
	return s
}

// acceptableHeader rejects any token whose JOSE header does not name the one
// algorithm this package uses. The HMAC check alone already fails for
// alg=none or an asymmetric algorithm, because the signature would not
// match; refusing the header explicitly makes that rule independent of how
// the signature comparison is written.
func acceptableHeader(segment string) bool {
	raw, err := base64.RawURLEncoding.DecodeString(segment)
	if err != nil {
		return false
	}
	var header struct {
		Alg string `json:"alg"`
	}
	if err := json.Unmarshal(raw, &header); err != nil {
		return false
	}
	return header.Alg == signingAlgorithm
}

func encodeSegment(value []byte) string {
	return base64.RawURLEncoding.EncodeToString(value)
}

func signSegment(secret []byte, unsigned string) string {
	mac := hmac.New(sha256.New, secret)
	_, _ = mac.Write([]byte(unsigned))
	return encodeSegment(mac.Sum(nil))
}
