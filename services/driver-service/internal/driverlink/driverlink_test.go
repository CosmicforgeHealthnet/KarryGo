package driverlink

import (
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/apperrors"
)

// ─── fakes ──────────────────────────────────────────────────────────────────

type fakeMode struct {
	mu        sync.Mutex
	presence  map[string]Presence
	accessN   int
	ended     []string
	accessErr error
}

func newFakeMode() *fakeMode { return &fakeMode{presence: map[string]Presence{}} }

func (m *fakeMode) FindByPhone(context.Context, string) (Account, bool, error) {
	return Account{}, false, nil
}
func (m *fakeMode) FindByEmail(context.Context, string) (Account, bool, error) {
	return Account{}, false, nil
}
func (m *fakeMode) Enroll(context.Context, string, string) (Account, error) { return Account{}, nil }
func (m *fakeMode) Access(_ context.Context, providerID, sessionID string) (Access, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.accessErr != nil {
		return Access{}, m.accessErr
	}
	m.accessN++
	return Access{Token: "mode:" + providerID + ":" + sessionID, ExpiresAt: time.Now().Add(15 * time.Minute)}, nil
}
func (m *fakeMode) Presence(_ context.Context, providerID string) (Presence, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.presence[providerID], nil
}
func (m *fakeMode) EndSession(_ context.Context, sessionID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ended = append(m.ended, sessionID)
	return nil
}
func (m *fakeMode) ListAccounts(context.Context, string, int) ([]Account, error) { return nil, nil }

type fakeIdentity struct {
	sessions map[string]Session         // token -> session
	links    map[string]map[Line]string // driver -> line -> provider
	locks    int
}

func (f *fakeIdentity) Authenticate(_ context.Context, token string) (Session, error) {
	s, ok := f.sessions[token]
	if !ok {
		return Session{}, apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}
	return s, nil
}
func (f *fakeIdentity) ModeAccount(_ context.Context, driverID string, line Line) (string, bool, error) {
	id, ok := f.links[driverID][line]
	return id, ok, nil
}
func (f *fakeIdentity) LinkedAccounts(_ context.Context, driverID string) (map[Line]string, error) {
	return f.links[driverID], nil
}
func (f *fakeIdentity) DriverFor(_ context.Context, line Line, providerID string) (string, bool, error) {
	for d, lines := range f.links {
		if lines[line] == providerID {
			return d, true, nil
		}
	}
	return "", false, nil
}
func (f *fakeIdentity) LockDriver(context.Context, string) (func(), error) {
	f.locks++
	return func() { f.locks-- }, nil
}

// driverToken builds a token whose claims say role/service driver. The fake
// identity decides whether it is valid; only the shape matters here.
func driverToken(name string) string {
	payload := base64.RawURLEncoding.EncodeToString([]byte(`{"role":"driver","service":"driver","sub":"` + name + `"}`))
	return "h." + payload + ".s"
}

func setup() (*Registry, *fakeIdentity, map[Line]*fakeMode) {
	r := New()
	modes := map[Line]*fakeMode{Taxi: newFakeMode(), Dispatch: newFakeMode(), Hauling: newFakeMode()}
	for line, m := range modes {
		r.RegisterMode(line, m)
	}
	id := &fakeIdentity{
		sessions: map[string]Session{driverToken("ada"): {DriverID: "d1", SessionID: "s1", ExpiresAt: time.Now().Add(15 * time.Minute)}},
		links:    map[string]map[Line]string{"d1": {Taxi: "t1", Hauling: "h1"}},
	}
	r.RegisterIdentity(id)
	return r, id, modes
}

// ─── Translate ──────────────────────────────────────────────────────────────

func TestTranslateSwapsTheHeaderForTheModeToken(t *testing.T) {
	r, _, _ := setup()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil)
	req.Header.Set("Authorization", "Bearer "+driverToken("ada"))
	out, err := r.Translate(req, "taxi")
	if err != nil {
		t.Fatal(err)
	}
	if got := out.Header.Get("Authorization"); got != "Bearer mode:t1:s1" {
		t.Fatalf("Authorization = %q", got)
	}
	if req.Header.Get("Authorization") == out.Header.Get("Authorization") {
		t.Fatal("the original request must not be modified")
	}
}

func TestTranslateSwapsTheQueryToken(t *testing.T) {
	r, _, _ := setup()
	req := httptest.NewRequest(http.MethodGet, "/ws/provider/x/location?token="+driverToken("ada")+"&a=1", nil)
	out, err := r.Translate(req, "hauling")
	if err != nil {
		t.Fatal(err)
	}
	if got := out.URL.Query().Get("token"); got != "mode:h1:s1" {
		t.Fatalf("token = %q", got)
	}
	if out.URL.Query().Get("a") != "1" || out.RequestURI != out.URL.RequestURI() {
		t.Fatalf("query or RequestURI not kept: %q", out.RequestURI)
	}
}

func TestTranslateLeavesOtherTokensAlone(t *testing.T) {
	r, _, _ := setup()
	for _, auth := range []string{"", "Bearer a.b.c", "Bearer not-a-jwt", "Basic xyz"} {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil)
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		out, err := r.Translate(req, "taxi")
		if err != nil || out != req {
			t.Fatalf("%q: request changed or err %v", auth, err)
		}
	}
	// The driver module's own routes are never translated.
	req := httptest.NewRequest(http.MethodGet, "/api/v1/driver/me", nil)
	req.Header.Set("Authorization", "Bearer "+driverToken("ada"))
	if out, err := r.Translate(req, "driver"); err != nil || out != req {
		t.Fatal("driver routes must pass through")
	}
}

func TestTranslateRefusesAModeNotJoined(t *testing.T) {
	r, _, _ := setup()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/provider/me", nil)
	req.Header.Set("Authorization", "Bearer "+driverToken("ada"))
	_, err := r.Translate(req, "dispatch")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Code != CodeNotEnrolled || appErr.Status != http.StatusForbidden {
		t.Fatalf("err = %v", err)
	}
}

func TestTranslateRefusesAnEndedSession(t *testing.T) {
	r, _, _ := setup()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil)
	req.Header.Set("Authorization", "Bearer "+driverToken("bola"))
	_, err := r.Translate(req, "taxi")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Status != http.StatusUnauthorized {
		t.Fatalf("err = %v", err)
	}
}

func TestTranslateWithoutTheDriverModuleRefusesDriverTokens(t *testing.T) {
	r := New()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/taxi/provider/me", nil)
	req.Header.Set("Authorization", "Bearer "+driverToken("ada"))
	if _, err := r.Translate(req, "taxi"); err == nil {
		t.Fatal("a driver token cannot be honoured without the driver module")
	}
}

func TestModeAccessIsCachedPerSessionAndForgotten(t *testing.T) {
	r, _, modes := setup()
	session := Session{DriverID: "d1", SessionID: "s1", ExpiresAt: time.Now().Add(15 * time.Minute)}
	for i := 0; i < 3; i++ {
		if _, err := r.ModeAccess(context.Background(), session, Taxi); err != nil {
			t.Fatal(err)
		}
	}
	if modes[Taxi].accessN != 1 {
		t.Fatalf("issued %d tokens, want 1", modes[Taxi].accessN)
	}
	r.Forget(context.Background(), "s1")
	if _, err := r.ModeAccess(context.Background(), session, Taxi); err != nil {
		t.Fatal(err)
	}
	if modes[Taxi].accessN != 2 {
		t.Fatalf("after Forget issued %d tokens, want 2", modes[Taxi].accessN)
	}
	for line, m := range modes {
		if len(m.ended) != 1 || m.ended[0] != "s1" {
			t.Fatalf("%s: EndSession calls %v", line, m.ended)
		}
	}
}

func TestModeAccessDoesNotCacheAFailure(t *testing.T) {
	r, _, modes := setup()
	modes[Taxi].accessErr = apperrors.Unavailable("Fleet corporate context could not be verified.", nil)
	session := Session{DriverID: "d1", SessionID: "s1", ExpiresAt: time.Now().Add(time.Minute)}
	if _, err := r.ModeAccess(context.Background(), session, Taxi); err == nil {
		t.Fatal("want the mode's error")
	}
	modes[Taxi].accessErr = nil
	if _, err := r.ModeAccess(context.Background(), session, Taxi); err != nil {
		t.Fatal(err)
	}
}

func TestModeAccessIsReissuedNearExpiry(t *testing.T) {
	r, _, modes := setup()
	session := Session{DriverID: "d1", SessionID: "s1", ExpiresAt: time.Now().Add(15 * time.Minute)}
	if _, err := r.ModeAccess(context.Background(), session, Taxi); err != nil {
		t.Fatal(err)
	}
	r.now = func() time.Time { return time.Now().Add(15*time.Minute - 10*time.Second) }
	if _, err := r.ModeAccess(context.Background(), session, Taxi); err != nil {
		t.Fatal(err)
	}
	if modes[Taxi].accessN != 2 {
		t.Fatalf("issued %d tokens, want a fresh one inside the refresh margin", modes[Taxi].accessN)
	}
}

// ─── GoOnline ───────────────────────────────────────────────────────────────

func TestGoOnlineRefusesWhileOnlineInAnotherMode(t *testing.T) {
	r, id, modes := setup()
	modes[Hauling].presence["h1"] = Presence{Online: true}
	_, err := r.GoOnline(context.Background(), Taxi, "t1")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Code != CodeOnlineElsewhere || appErr.Status != http.StatusConflict {
		t.Fatalf("err = %v", err)
	}
	if appErr.Details["service_line"] != "hauling" || appErr.Details["active_job"] != false {
		t.Fatalf("details = %v", appErr.Details)
	}
	if id.locks != 0 {
		t.Fatal("a refused check must release the lock")
	}
}

func TestGoOnlineNamesAnActiveJob(t *testing.T) {
	r, _, modes := setup()
	modes[Hauling].presence["h1"] = Presence{ActiveJob: true}
	_, err := r.GoOnline(context.Background(), Taxi, "t1")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Details["active_job"] != true {
		t.Fatalf("err = %v", err)
	}
}

func TestGoOnlineAllowsAndHoldsTheLock(t *testing.T) {
	r, id, modes := setup()
	modes[Taxi].presence["t1"] = Presence{Online: true} // its own mode does not count
	release, err := r.GoOnline(context.Background(), Taxi, "t1")
	if err != nil {
		t.Fatal(err)
	}
	if id.locks != 1 {
		t.Fatalf("locks = %d, want 1 while held", id.locks)
	}
	release()
	if id.locks != 0 {
		t.Fatal("release must unlock")
	}
}

func TestGoOnlinePassesUnlinkedAccountsAndModesRunAlone(t *testing.T) {
	r, _, _ := setup()
	if _, err := r.GoOnline(context.Background(), Dispatch, "someone-else"); err != nil {
		t.Fatal(err)
	}
	var none *Registry
	release, err := none.GoOnline(context.Background(), Taxi, "t1")
	if err != nil {
		t.Fatal(err)
	}
	release()
	if err := (Gate{Line: Taxi}).StillAllowed(context.Background(), "t1"); err != nil {
		t.Fatal(err)
	}
}

func TestStillAllowedRefusesOnlyForAnotherMode(t *testing.T) {
	r, _, modes := setup()
	if err := r.StillAllowed(context.Background(), Taxi, "t1"); err != nil {
		t.Fatal(err)
	}
	modes[Hauling].presence["h1"] = Presence{Online: true}
	if err := r.StillAllowed(context.Background(), Taxi, "t1"); err == nil {
		t.Fatal("want a refusal while online elsewhere")
	}
}

// ─── helpers ────────────────────────────────────────────────────────────────

func TestModeSessionIDIsStableAndPerMode(t *testing.T) {
	a, b := ModeSessionID("s1", Taxi), ModeSessionID("s1", Taxi)
	if a != b || a == ModeSessionID("s1", Hauling) || a == ModeSessionID("s2", Taxi) {
		t.Fatal("ModeSessionID must be deterministic per session and mode")
	}
}

func TestExtrasFromDropsTheTokens(t *testing.T) {
	extras := ExtrasFrom(struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		ExpiresIn    int    `json:"expires_in"`
		ExpiresSecs  int    `json:"expires_in_seconds"`
		Mode         string `json:"providerMode"`
	}{"a", "r", 1, 2, "INDEPENDENT"})
	if len(extras) != 1 || extras["providerMode"] != "INDEPENDENT" {
		t.Fatalf("extras = %v", extras)
	}
}

func TestIsDriverToken(t *testing.T) {
	if !IsDriverToken(driverToken("x")) {
		t.Fatal("driver token not recognised")
	}
	mode := "h." + base64.RawURLEncoding.EncodeToString([]byte(`{"role":"taxi_provider","service":"taxi"}`)) + ".s"
	if IsDriverToken(mode) || IsDriverToken("garbage") || IsDriverToken("a.!!.c") {
		t.Fatal("only driver tokens count")
	}
}
