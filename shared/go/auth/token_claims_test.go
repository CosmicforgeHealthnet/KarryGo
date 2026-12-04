package auth

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"
)

func baseClaims(now time.Time) Claims {
	return Claims{Subject: "u1", Role: "r", Service: "s", SessionID: "sess", ExpiresAt: now.Add(time.Hour).Unix()}
}

func TestVerifyRejectsForeignAlgorithms(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	signer := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now })
	token, err := signer.Sign(baseClaims(now))
	if err != nil {
		t.Fatal(err)
	}
	parts := strings.Split(token, ".")
	for _, alg := range []string{"none", "RS256", "HS512", ""} {
		header, _ := json.Marshal(map[string]string{"alg": alg, "typ": "JWT"})
		h := base64.RawURLEncoding.EncodeToString(header)
		forged := h + "." + parts[1] + "." + signSegment([]byte("secret"), h+"."+parts[1])
		if _, err := signer.Verify(forged); !errors.Is(err, ErrInvalidToken) {
			t.Fatalf("alg %q accepted: %v", alg, err)
		}
		if _, err := signer.Verify(h + "." + parts[1] + "."); !errors.Is(err, ErrInvalidToken) {
			t.Fatalf("unsigned alg %q accepted: %v", alg, err)
		}
	}
}

func TestVerifyEnforcesNotBefore(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	signer := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now })
	claims := baseClaims(now)
	claims.NotBefore = now.Add(time.Minute).Unix()
	token, _ := signer.Sign(claims)
	if _, err := signer.Verify(token); !errors.Is(err, ErrInvalidToken) {
		t.Fatalf("future nbf accepted: %v", err)
	}
	claims.NotBefore = now.Add(-time.Minute).Unix()
	token, _ = signer.Sign(claims)
	if _, err := signer.Verify(token); err != nil {
		t.Fatalf("past nbf rejected: %v", err)
	}
}

func TestIssuerAudienceOptIn(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	plain := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now })
	scoped := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now }).WithIssuerAudience("fleet", "fleet-web")

	plainToken, _ := plain.Sign(baseClaims(now))
	if strings.Contains(decodePayload(t, plainToken), "iss") {
		t.Fatal("plain signer must not stamp iss")
	}
	if _, err := scoped.Verify(plainToken); !errors.Is(err, ErrInvalidToken) {
		t.Fatalf("token without iss/aud accepted by scoped signer: %v", err)
	}
	scopedToken, _ := scoped.Sign(baseClaims(now))
	if _, err := scoped.Verify(scopedToken); err != nil {
		t.Fatalf("scoped token rejected: %v", err)
	}
	if _, err := plain.Verify(scopedToken); err != nil {
		t.Fatalf("plain signer must ignore iss/aud: %v", err)
	}
	wrongAud := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now }).WithIssuerAudience("fleet", "other")
	other, _ := wrongAud.Sign(baseClaims(now))
	if _, err := scoped.Verify(other); !errors.Is(err, ErrInvalidToken) {
		t.Fatalf("wrong audience accepted: %v", err)
	}
	wrongIss := NewTokenSigner([]byte("secret")).WithClock(func() time.Time { return now }).WithIssuerAudience("evil", "fleet-web")
	other, _ = wrongIss.Sign(baseClaims(now))
	if _, err := scoped.Verify(other); !errors.Is(err, ErrInvalidToken) {
		t.Fatalf("wrong issuer accepted: %v", err)
	}
}

func decodePayload(t *testing.T, token string) string {
	t.Helper()
	raw, err := base64.RawURLEncoding.DecodeString(strings.Split(token, ".")[1])
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}
