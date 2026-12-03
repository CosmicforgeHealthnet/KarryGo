package middleware

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/auth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// Spec 64.1 / 71.6.1: Fleet's corporate authentication refuses tokens with
// the wrong audience or issuer, alg=none, a foreign algorithm, an expired or
// not-yet-valid token, and a token whose session has been revoked.

const jwtTestSecret = "fleet-jwt-claims-test-secret"

func jwtTestRouter(signer *auth.TokenSigner, sessions SessionStatusChecker) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(respond.ErrorHandler())
	router.Use(CorporateBearer(signer))
	router.Use(ResolveTenant(fakeResolver{membership: tenant.Membership{
		OrganizationID: "org_1", OrganizationUserID: "ou_1", Status: tenant.MembershipStatusActive,
	}}, sessions))
	router.GET("/x", func(c *gin.Context) { c.Status(http.StatusOK) })
	return router
}

func fleetClaims(now time.Time) auth.Claims {
	return auth.Claims{Subject: "usr_1", Role: CorporateRoleOrganizationUser, Service: config.ServiceName,
		SessionID: "ses_1", Type: auth.TokenTypeAccess, ExpiresAt: now.Add(10 * time.Minute).Unix()}
}

// rawToken signs an arbitrary header and claims with the shared secret, so a
// test can produce tokens the production signer never would.
func rawToken(t *testing.T, header map[string]string, claims auth.Claims, sign bool) string {
	t.Helper()
	h, _ := json.Marshal(header)
	c, _ := json.Marshal(claims)
	unsigned := base64.RawURLEncoding.EncodeToString(h) + "." + base64.RawURLEncoding.EncodeToString(c)
	if !sign {
		return unsigned + "."
	}
	mac := hmac.New(sha256.New, []byte(jwtTestSecret))
	mac.Write([]byte(unsigned))
	return unsigned + "." + base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func callWith(router *gin.Engine, token string) int {
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec.Code
}

func TestCorporateBearer_RejectsBadTokens(t *testing.T) {
	now := time.Now()
	fleetSigner := auth.NewTokenSigner([]byte(jwtTestSecret)).WithIssuerAudience("karrygo-fleet", "fleet-partner-web")
	router := jwtTestRouter(fleetSigner, fakeSessionChecker{status: "ACTIVE"})

	valid, err := fleetSigner.Sign(fleetClaims(now))
	if err != nil {
		t.Fatal(err)
	}
	if code := callWith(router, valid); code != http.StatusOK {
		t.Fatalf("valid token = %d, want 200", code)
	}

	wrongAudience, _ := auth.NewTokenSigner([]byte(jwtTestSecret)).WithIssuerAudience("karrygo-fleet", "another-app").Sign(fleetClaims(now))
	wrongIssuer, _ := auth.NewTokenSigner([]byte(jwtTestSecret)).WithIssuerAudience("someone-else", "fleet-partner-web").Sign(fleetClaims(now))
	noIssuerAudience, _ := auth.NewTokenSigner([]byte(jwtTestSecret)).Sign(fleetClaims(now))

	expiredClaims := fleetClaims(now)
	expiredClaims.Issuer, expiredClaims.Audience = "karrygo-fleet", "fleet-partner-web"
	expiredClaims.ExpiresAt = now.Add(-time.Minute).Unix()
	expired, _ := fleetSigner.Sign(expiredClaims)

	futureClaims := fleetClaims(now)
	futureClaims.Issuer, futureClaims.Audience = "karrygo-fleet", "fleet-partner-web"
	futureClaims.NotBefore = now.Add(5 * time.Minute).Unix()
	notYetValid, _ := fleetSigner.Sign(futureClaims)

	good := fleetClaims(now)
	good.Issuer, good.Audience = "karrygo-fleet", "fleet-partner-web"

	cases := map[string]string{
		"wrong audience":        wrongAudience,
		"wrong issuer":          wrongIssuer,
		"missing iss/aud":       noIssuerAudience,
		"alg none unsigned":     rawToken(t, map[string]string{"alg": "none", "typ": "JWT"}, good, false),
		"alg none signed":       rawToken(t, map[string]string{"alg": "none", "typ": "JWT"}, good, true),
		"wrong algorithm RS256": rawToken(t, map[string]string{"alg": "RS256", "typ": "JWT"}, good, true),
		"wrong algorithm HS512": rawToken(t, map[string]string{"alg": "HS512", "typ": "JWT"}, good, true),
		"expired":               expired,
		"not yet valid":         notYetValid,
		"tampered signature":    valid[:len(valid)-2] + strings.Repeat("A", 2),
	}
	for name, token := range cases {
		if code := callWith(router, token); code != http.StatusUnauthorized {
			t.Errorf("%s: status %d, want 401", name, code)
		}
	}
}

func TestCorporateBearer_RejectsRevokedSession(t *testing.T) {
	now := time.Now()
	signer := auth.NewTokenSigner([]byte(jwtTestSecret)).WithIssuerAudience("karrygo-fleet", "fleet-partner-web")
	token, _ := signer.Sign(fleetClaims(now))
	if code := callWith(jwtTestRouter(signer, fakeSessionChecker{status: "REVOKED"}), token); code != http.StatusUnauthorized {
		t.Fatalf("revoked session = %d, want 401", code)
	}
	if code := callWith(jwtTestRouter(signer, fakeSessionChecker{status: "COMPROMISED"}), token); code != http.StatusUnauthorized {
		t.Fatalf("compromised session = %d, want 401", code)
	}
}

// Without JWT_ISSUER/JWT_AUDIENCE Fleet keeps accepting tokens that carry no
// iss/aud (the default, so other configurations are unchanged).
func TestCorporateBearer_IssuerAudienceOptional(t *testing.T) {
	signer := auth.NewTokenSigner([]byte(jwtTestSecret))
	token, _ := signer.Sign(fleetClaims(time.Now()))
	if code := callWith(jwtTestRouter(signer, fakeSessionChecker{status: "ACTIVE"}), token); code != http.StatusOK {
		t.Fatalf("token without iss/aud and unconfigured signer = %d, want 200", code)
	}
}
