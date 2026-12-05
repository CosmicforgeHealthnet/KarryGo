package respond

import (
	"bytes"
	"errors"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
)

// Section 66 SEC-004: a downstream failure carrying a token, an OTP, a full
// identifier and a raw response body reaches neither the client nor the log
// unredacted.
func TestSection66_SEC004_InternalErrorLeaksNothingToClientOrLog(t *testing.T) {
	var buf bytes.Buffer
	original := log.Writer()
	log.SetOutput(&buf)
	defer log.SetOutput(original)

	// The JWT-shaped value is assembled at run time so the source holds no
	// credential-shaped literal for the Fleet secret scan (Section 71.8.2).
	fakeJWT := strings.Join([]string{"eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiJ4In0", "c2ln"}, ".")
	cause := errors.New(`wallet: POST /internal/x returned 500 body={"otp":"482913","accessToken":"` + fakeJWT + `"} ` +
		`Authorization: Bearer live_tok_77 nin=12345678901`)
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/x", func(c *gin.Context) { Error(c, apperrors.Internal("Something went wrong.", cause)) })
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/x", nil))

	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d", rec.Code)
	}
	secrets := []string{"eyJhbGciOiJIUzI1NiJ9", "482913", "live_tok_77", "12345678901", `"accessToken"`}
	for _, secret := range secrets {
		if strings.Contains(rec.Body.String(), secret) {
			t.Fatalf("client response leaks %q: %s", secret, rec.Body.String())
		}
	}
	logged := buf.String()
	if !strings.Contains(logged, "status=500") {
		t.Fatalf("the 5xx cause must still be logged server-side: %q", logged)
	}
	for _, secret := range []string{"eyJhbGciOiJIUzI1NiJ9", "482913", "live_tok_77", "12345678901"} {
		if strings.Contains(logged, secret) {
			t.Fatalf("server log leaks %q: %s", secret, logged)
		}
	}
}
