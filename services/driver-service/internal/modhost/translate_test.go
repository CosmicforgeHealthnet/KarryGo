package modhost

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"cosmicforge/logistics/shared/go/apperrors"
)

func TestRouterTranslatesBeforeTheOwningMode(t *testing.T) {
	var seenMode, seenAuth string
	taxi := fakeMode("taxi", 200)
	inner := taxi.Handler
	taxi.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seenAuth = r.Header.Get("Authorization")
		inner.ServeHTTP(w, r)
	})
	router := NewRouter([]*Module{taxi, fakeMode("dispatch", 200)}).WithTranslator(func(req *http.Request, mode string) (*http.Request, error) {
		seenMode = mode
		out := req.Clone(req.Context())
		out.Header.Set("Authorization", "Bearer mode-token")
		return out, nil
	})
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil)
	req.Header.Set("Authorization", "Bearer driver-token")
	router.ServeHTTP(rec, req)
	if rec.Code != 200 || seenMode != "taxi" || seenAuth != "Bearer mode-token" {
		t.Fatalf("code=%d mode=%q auth=%q", rec.Code, seenMode, seenAuth)
	}
}

func TestRouterWritesTranslatorErrorsInTheEnvelope(t *testing.T) {
	called := false
	taxi := fakeMode("taxi", 200)
	taxi.Handler = http.HandlerFunc(func(http.ResponseWriter, *http.Request) { called = true })
	router := NewRouter([]*Module{taxi}).WithTranslator(func(*http.Request, string) (*http.Request, error) {
		e := apperrors.Forbidden("You haven't joined Taxi yet.", nil)
		e.Code = "not_enrolled"
		return nil, e
	})
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil))
	if called {
		t.Fatal("the mode must not run when translation fails")
	}
	var body struct {
		Success bool `json:"success"`
		Error   struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if rec.Code != http.StatusForbidden || body.Success || body.Error.Code != "not_enrolled" {
		t.Fatalf("code=%d body=%s", rec.Code, rec.Body.String())
	}
}

func TestRouterDoesNotTranslateHostRoutes(t *testing.T) {
	router := NewRouter([]*Module{fakeMode("taxi", 200)}).WithTranslator(func(*http.Request, string) (*http.Request, error) {
		t.Fatal("host routes must not be translated")
		return nil, nil
	})
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rec.Code != 200 {
		t.Fatalf("health = %d", rec.Code)
	}
}

func TestOwnerOfDriverAccount(t *testing.T) {
	for path, want := range map[string]string{
		"/api/v1/driver/auth/start":         "driver",
		"/internal/driver/v1/x":             "driver",
		"/api/v1/drivers":                   "dispatch",
		"/api/v1/driver/modes/taxi/session": "driver",
	} {
		if got := ownerOf(path); got != want {
			t.Errorf("ownerOf(%q) = %q, want %q", path, got, want)
		}
	}
}
