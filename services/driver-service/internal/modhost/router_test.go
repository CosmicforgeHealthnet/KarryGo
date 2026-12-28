package modhost

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/fleetevents"
)

// fakeMode answers every request with a fixed status and its own name.
func fakeMode(name string, status int, routes ...Route) *Module {
	return &Module{
		Name:   name,
		Routes: routes,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			body, _ := io.ReadAll(r.Body)
			w.Header().Set("X-Mode", name)
			w.WriteHeader(status)
			_, _ = w.Write([]byte(name + ":" + r.URL.Path + ":" + string(body)))
		}),
	}
}

func get(path string) Route  { return Route{Method: http.MethodGet, Path: path} }
func post(path string) Route { return Route{Method: http.MethodPost, Path: path} }

var ingest = post(fleetevents.IngestPath)

func TestOwnerOf(t *testing.T) {
	cases := map[string]string{
		"/api/v1/taxi":                         "taxi",
		"/api/v1/taxi/provider/me":             "taxi",
		"/internal/taxi/v1/admin/x":            "taxi",
		"/api/v1/taxibooking":                  "dispatch", // a prefix must end on a segment
		"/api/v1/hauling/customer/bookings/1":  "hauling",
		"/internal/hauling/v1/customer-share":  "hauling",
		"/api/v1/provider/trips":               "dispatch",
		"/api/v1/customer/dispatch/bookings":   "dispatch",
		"/internal/dispatch/v1/customer-share": "dispatch",
		"/ws/provider/abc":                     "dispatch",
	}
	for path, want := range cases {
		if got := ownerOf(path); got != want {
			t.Errorf("ownerOf(%q) = %q, want %q", path, got, want)
		}
	}
}

func TestCheckOwnershipAcceptsTheRealLayout(t *testing.T) {
	modules := []*Module{
		fakeMode("taxi", 200, get("/health"), get("/ready"), get("/api/v1/taxi/meta"), get("/internal/taxi/v1/admin/x"), ingest),
		fakeMode("dispatch", 200, get("/health"), get("/ready"), get("/api/v1/provider/trips"), get("/ws/provider/:id"), ingest),
		fakeMode("hauling", 200, get("/health"), get("/ready"), get("/api/v1/hauling/meta"), ingest),
	}
	if err := CheckOwnership(modules); err != nil {
		t.Fatal(err)
	}
}

func TestCheckOwnershipRefusesARouteAnotherModeOwns(t *testing.T) {
	modules := []*Module{
		fakeMode("taxi", 200, get("/api/v1/taxi/meta")),
		fakeMode("hauling", 200, get("/api/v1/taxi/stolen")),
		fakeMode("dispatch", 200, get("/api/v1/hauling/also-stolen")),
	}
	err := CheckOwnership(modules)
	if err == nil {
		t.Fatal("expected an ownership error")
	}
	for _, want := range []string{"hauling registered GET /api/v1/taxi/stolen", "dispatch registered GET /api/v1/hauling/also-stolen"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error %q does not mention %q", err, want)
		}
	}
}

func TestRouterSendsEachPathToItsMode(t *testing.T) {
	router := NewRouter([]*Module{fakeMode("taxi", 200), fakeMode("dispatch", 200), fakeMode("hauling", 200)})
	for path, mode := range map[string]string{
		"/api/v1/taxi/provider/me":           "taxi",
		"/api/v1/hauling/provider/me":        "hauling",
		"/api/v1/customer/dispatch/bookings": "dispatch",
	} {
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		if got := rec.Header().Get("X-Mode"); got != mode {
			t.Errorf("%s served by %q, want %q", path, got, mode)
		}
	}
}

func TestRouterWithoutDispatchAnswersNotFoundForItsPaths(t *testing.T) {
	router := NewRouter([]*Module{fakeMode("taxi", 200)})
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/v1/provider/trips", nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status %d, want 404", rec.Code)
	}
}

func TestReadyNeedsEveryMode(t *testing.T) {
	ok := NewRouter([]*Module{fakeMode("taxi", 200), fakeMode("hauling", 200)})
	rec := httptest.NewRecorder()
	ok.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/ready", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("all ready: status %d", rec.Code)
	}
	bad := NewRouter([]*Module{fakeMode("taxi", 200), fakeMode("hauling", 503)})
	rec = httptest.NewRecorder()
	bad.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/ready", nil))
	if rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), `"hauling"`) {
		t.Fatalf("one not ready: status %d body %s", rec.Code, rec.Body)
	}
}

func fanOut(t *testing.T, modules ...*Module) *httptest.ResponseRecorder {
	t.Helper()
	rec := httptest.NewRecorder()
	NewRouter(modules).ServeHTTP(rec, httptest.NewRequest(http.MethodPost, fleetevents.IngestPath, strings.NewReader(`{"eventId":"e1"}`)))
	return rec
}

func TestFanOutDeliversTheSameBodyToEveryMode(t *testing.T) {
	var seen []string
	record := func(name string) *Module {
		m := fakeMode(name, 200, ingest)
		inner := m.Handler
		m.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			body, _ := io.ReadAll(r.Body)
			seen = append(seen, name+"="+string(body))
			r.Body = io.NopCloser(strings.NewReader(string(body)))
			inner.ServeHTTP(w, r)
		})
		return m
	}
	rec := fanOut(t, record("taxi"), record("dispatch"), record("hauling"))
	if rec.Code != 200 {
		t.Fatalf("status %d", rec.Code)
	}
	want := `taxi={"eventId":"e1"} dispatch={"eventId":"e1"} hauling={"eventId":"e1"}`
	if got := strings.Join(seen, " "); got != want {
		t.Fatalf("got %s, want %s", got, want)
	}
}

func TestFanOutSkipsModesThatRefuseTheSignature(t *testing.T) {
	// Signed for taxi only: dispatch and hauling hold other secrets.
	rec := fanOut(t, fakeMode("taxi", 200, ingest), fakeMode("dispatch", 401, ingest), fakeMode("hauling", 403, ingest))
	if rec.Code != 200 || rec.Header().Get("X-Mode") != "taxi" {
		t.Fatalf("status %d from %q, want 200 from taxi", rec.Code, rec.Header().Get("X-Mode"))
	}
}

func TestFanOutRetryableFailureWins(t *testing.T) {
	rec := fanOut(t, fakeMode("taxi", 200, ingest), fakeMode("dispatch", 422, ingest), fakeMode("hauling", 503, ingest))
	if rec.Code != 503 {
		t.Fatalf("status %d, want 503 so the sender retries", rec.Code)
	}
}

func TestFanOutPermanentRejectionBeatsSuccess(t *testing.T) {
	rec := fanOut(t, fakeMode("taxi", 200, ingest), fakeMode("hauling", 422, ingest))
	if rec.Code != 422 {
		t.Fatalf("status %d, want 422", rec.Code)
	}
}

func TestFanOutAllRefusedReturnsTheRefusal(t *testing.T) {
	rec := fanOut(t, fakeMode("taxi", 401, ingest), fakeMode("hauling", 401, ingest))
	if rec.Code != 401 {
		t.Fatalf("status %d, want 401", rec.Code)
	}
}

func TestFanOutOnlyReachesModesWithTheRoute(t *testing.T) {
	rec := fanOut(t, fakeMode("taxi", 200, ingest), fakeMode("dispatch", 500))
	if rec.Code != 200 {
		t.Fatalf("status %d: dispatch did not register the route and must not be asked", rec.Code)
	}
}

func TestLoadModeEnvPrefixesSharedKeys(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, ".env")
	if err := os.WriteFile(path, []byte("FLEET_PARTNER_SERVICE_SECRET=taxi-secret\nMODHOST_TEST_PLAIN=plain\nMODHOST_TEST_KEPT=from-file\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("MODHOST_TEST_KEPT", "from-env")
	for _, k := range []string{"FLEET_PARTNER_SERVICE_SECRET", "TAXI_FLEET_PARTNER_SERVICE_SECRET", "MODHOST_TEST_PLAIN"} {
		t.Setenv(k, "")
		os.Unsetenv(k)
	}
	if err := LoadModeEnv(path, "TAXI"); err != nil {
		t.Fatal(err)
	}
	if got := os.Getenv("TAXI_FLEET_PARTNER_SERVICE_SECRET"); got != "taxi-secret" {
		t.Errorf("prefixed shared key = %q", got)
	}
	if _, set := os.LookupEnv("FLEET_PARTNER_SERVICE_SECRET"); set {
		t.Error("the unprefixed shared key must not be set from a mode file")
	}
	if got := os.Getenv("MODHOST_TEST_PLAIN"); got != "plain" {
		t.Errorf("plain key = %q", got)
	}
	if got := os.Getenv("MODHOST_TEST_KEPT"); got != "from-env" {
		t.Errorf("the environment must win over the file, got %q", got)
	}
	if err := LoadModeEnv(filepath.Join(dir, "missing.env"), "TAXI"); err != nil {
		t.Errorf("a missing file is not an error: %v", err)
	}
}

func TestConfigFromEnv(t *testing.T) {
	t.Setenv("DRIVER_HTTP_ADDR", "")
	t.Setenv("DRIVER_MODES", "hauling,taxi")
	t.Setenv("DRIVER_LEGACY_LISTENERS", "taxi=:8102, hauling=:8104")
	cfg, err := ConfigFromEnv([]string{"taxi", "dispatch", "hauling"})
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Addr != DefaultAddr || strings.Join(cfg.Modes, ",") != "hauling,taxi" || cfg.Legacy["taxi"] != ":8102" || cfg.Legacy["hauling"] != ":8104" {
		t.Fatalf("unexpected config %+v", cfg)
	}
	t.Setenv("DRIVER_MODES", "taxi,trains")
	if _, err := ConfigFromEnv([]string{"taxi"}); err == nil {
		t.Fatal("an unknown mode must be refused")
	}
}
