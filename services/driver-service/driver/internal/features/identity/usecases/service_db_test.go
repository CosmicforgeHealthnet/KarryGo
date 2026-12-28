package usecases_test

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/driver/internal/database"
	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/repositories"
	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/usecases"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/outbox"
)

// These tests need a real PostgreSQL. Each one runs in its own throwaway
// schema of DRIVER_TEST_DATABASE_URL, so they never see each other's rows.

// ─── a fake mode ────────────────────────────────────────────────────────────

type fakeMode struct {
	mu       sync.Mutex
	line     driverlink.Line
	accounts []driverlink.Account
	enrolls  int
	ended    []string
}

func (m *fakeMode) add(phone, email, first string) driverlink.Account {
	m.mu.Lock()
	defer m.mu.Unlock()
	a := driverlink.Account{ProviderID: uuid.NewString(), Phone: phone, Email: email, FirstName: first}
	m.accounts = append(m.accounts, a)
	return a
}

func (m *fakeMode) FindByPhone(_ context.Context, phone string) (driverlink.Account, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, a := range m.accounts {
		if a.Phone != "" && a.Phone == phone {
			return a, true, nil
		}
	}
	return driverlink.Account{}, false, nil
}

func (m *fakeMode) FindByEmail(_ context.Context, email string) (driverlink.Account, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, a := range m.accounts {
		if a.Email != "" && strings.EqualFold(a.Email, email) {
			return a, true, nil
		}
	}
	return driverlink.Account{}, false, nil
}

func (m *fakeMode) Enroll(ctx context.Context, phone, email string) (driverlink.Account, error) {
	if a, ok, _ := m.FindByPhone(ctx, phone); ok && phone != "" {
		return a, nil
	}
	m.mu.Lock()
	m.enrolls++
	m.mu.Unlock()
	return m.add(phone, email, ""), nil
}

func (m *fakeMode) Access(_ context.Context, providerID, sessionID string) (driverlink.Access, error) {
	return driverlink.Access{Token: string(m.line) + ":" + providerID, ExpiresAt: time.Now().Add(15 * time.Minute)}, nil
}

func (m *fakeMode) Presence(context.Context, string) (driverlink.Presence, error) {
	return driverlink.Presence{}, nil
}

func (m *fakeMode) EndSession(_ context.Context, sessionID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ended = append(m.ended, sessionID)
	return nil
}

func (m *fakeMode) ListAccounts(_ context.Context, afterID string, limit int) ([]driverlink.Account, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []driverlink.Account
	for _, a := range m.accounts {
		if a.ProviderID > afterID {
			out = append(out, a)
		}
	}
	// Keyset order, as the real directories return it.
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j].ProviderID < out[j-1].ProviderID; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// ─── harness ────────────────────────────────────────────────────────────────

type harness struct {
	svc   *usecases.Service
	pool  *pgxpool.Pool
	modes map[driverlink.Line]*fakeMode
	reg   *driverlink.Registry
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	url := os.Getenv("DRIVER_TEST_DATABASE_URL")
	if url == "" {
		t.Skip("DRIVER_TEST_DATABASE_URL is not set")
	}
	if !strings.Contains(url, "test") {
		t.Fatalf("DRIVER_TEST_DATABASE_URL must name a test database")
	}
	ctx := context.Background()
	schema := "drvtest_" + strings.ReplaceAll(uuid.NewString()[:13], "-", "")

	admin, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		admin.Close()
		t.Fatal(err)
	}
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema + ",public"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	// Registered first so it runs last: the pool closes before the schema goes.
	t.Cleanup(func() {
		if _, err := admin.Exec(context.Background(), "DROP SCHEMA "+schema+" CASCADE"); err != nil {
			t.Errorf("drop test schema: %v", err)
		}
		admin.Close()
	})
	t.Cleanup(pool.Close)

	if err := database.ApplyMigrations(ctx, pool, "../../../../migrations"); err != nil {
		t.Fatal(err)
	}
	store, err := outbox.NewStore(pool, "driver_outbox")
	if err != nil {
		t.Fatal(err)
	}
	reg := driverlink.New()
	modes := map[driverlink.Line]*fakeMode{}
	for _, line := range driverlink.Lines {
		modes[line] = &fakeMode{line: line}
		reg.RegisterMode(line, modes[line])
	}
	svc := usecases.NewService(usecases.Options{
		Repo:               repositories.NewPostgres(pool),
		Outbox:             store,
		Registry:           reg,
		AccessTokenSecret:  []byte("test-access-secret"),
		RefreshTokenSecret: []byte("test-refresh-secret"),
		OTPSecret:          []byte("test-otp-secret"),
		AccessTokenTTL:     15 * time.Minute,
		RefreshTokenTTL:    24 * time.Hour,
		OTPTTL:             5 * time.Minute,
		OTPMaxAttempts:     3,
		OTPRateWindow:      10 * time.Minute,
		OTPMaxRequests:     3,
		OTPDebug:           true,
	})
	reg.RegisterIdentity(svc)
	return &harness{svc: svc, pool: pool, modes: modes, reg: reg}
}

func (h *harness) signIn(t *testing.T, phone string) usecases.TokenResult {
	t.Helper()
	ctx := context.Background()
	start, err := h.svc.Start(ctx, phone, "")
	if err != nil {
		t.Fatal(err)
	}
	result, err := h.svc.Verify(ctx, usecases.VerifyInput{Phone: phone, OTP: start.DebugOTP, ChallengeID: start.ChallengeID})
	if err != nil {
		t.Fatal(err)
	}
	return result
}

func (h *harness) count(t *testing.T, query string, args ...any) int {
	t.Helper()
	var n int
	if err := h.pool.QueryRow(context.Background(), query, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func statusOf(err error) int {
	var appErr *apperrors.Error
	if errors.As(err, &appErr) {
		return appErr.Status
	}
	return 0
}

// ─── tests ──────────────────────────────────────────────────────────────────

func TestSignInCreatesTheDriverAndLinksTheirAccounts(t *testing.T) {
	h := newHarness(t)
	h.modes[driverlink.Hauling].add("+2348011110001", "", "Emeka")
	h.modes[driverlink.Taxi].add("+2348099999999", "", "Someone Else")

	result := h.signIn(t, "08011110001")
	if result.AccessToken == "" || result.RefreshToken == "" {
		t.Fatal("tokens missing")
	}
	if len(result.Enrollments) != 1 || result.Enrollments[0].ServiceLine != "hauling" {
		t.Fatalf("enrollments = %+v", result.Enrollments)
	}
	if result.Driver.FirstName != "Emeka" {
		t.Fatalf("profile not filled from the linked account: %+v", result.Driver)
	}
	if n := h.count(t, `SELECT count(*) FROM driver_outbox WHERE event_type = $1`, usecases.EventDriverLinked); n != 1 {
		t.Fatalf("linked events = %d, want 1", n)
	}

	// Signing in again links nothing new and keeps one driver.
	h.signIn(t, "+2348011110001")
	if n := h.count(t, `SELECT count(*) FROM drivers`); n != 1 {
		t.Fatalf("drivers = %d", n)
	}
	if n := h.count(t, `SELECT count(*) FROM driver_outbox`); n != 1 {
		t.Fatalf("outbox rows = %d after a second sign-in", n)
	}
}

func TestVerifyRefusesWrongExpiredAndReplayedCodes(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	start, err := h.svc.Start(ctx, "+2348011110002", "")
	if err != nil {
		t.Fatal(err)
	}
	wrong := "000000"
	if wrong == start.DebugOTP {
		wrong = "111111"
	}
	_, err = h.svc.Verify(ctx, usecases.VerifyInput{Phone: "+2348011110002", OTP: wrong, ChallengeID: start.ChallengeID})
	if statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("wrong code: %v", err)
	}
	// A code for one number cannot sign in another.
	_, err = h.svc.Verify(ctx, usecases.VerifyInput{Phone: "+2348011110003", OTP: start.DebugOTP, ChallengeID: start.ChallengeID})
	if statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("other number: %v", err)
	}
	input := usecases.VerifyInput{Phone: "+2348011110002", OTP: start.DebugOTP, ChallengeID: start.ChallengeID}
	if _, err := h.svc.Verify(ctx, input); err != nil {
		t.Fatal(err)
	}
	if _, err := h.svc.Verify(ctx, input); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("replay: %v", err)
	}

	// Expired.
	start, err = h.svc.Start(ctx, "+2348011110002", "")
	if err != nil {
		t.Fatal(err)
	}
	h.svc.WithClock(func() time.Time { return time.Now().Add(6 * time.Minute) })
	_, err = h.svc.Verify(ctx, usecases.VerifyInput{Phone: "+2348011110002", OTP: start.DebugOTP, ChallengeID: start.ChallengeID})
	if statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("expired: %v", err)
	}
}

func TestTooManyAttemptsLockTheCode(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	start, err := h.svc.Start(ctx, "+2348011110004", "")
	if err != nil {
		t.Fatal(err)
	}
	wrong := "000000"
	if wrong == start.DebugOTP {
		wrong = "111111"
	}
	for i := 0; i < 3; i++ {
		_, _ = h.svc.Verify(ctx, usecases.VerifyInput{Phone: "+2348011110004", OTP: wrong, ChallengeID: start.ChallengeID})
	}
	_, err = h.svc.Verify(ctx, usecases.VerifyInput{Phone: "+2348011110004", OTP: start.DebugOTP, ChallengeID: start.ChallengeID})
	if statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("the right code after too many attempts must fail: %v", err)
	}
}

func TestStartIsRateLimited(t *testing.T) {
	h := newHarness(t)
	for i := 0; i < 3; i++ {
		if _, err := h.svc.Start(context.Background(), "+2348011110005", ""); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := h.svc.Start(context.Background(), "+2348011110005", ""); statusOf(err) != http.StatusTooManyRequests {
		t.Fatalf("fourth code: %v", err)
	}
}

func TestRefreshRotatesAndEndsTheOldSession(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	h.modes[driverlink.Taxi].add("+2348011110006", "", "Ada")
	first := h.signIn(t, "+2348011110006")
	session, err := h.svc.Authenticate(ctx, first.AccessToken)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := h.reg.ModeAccess(ctx, session, driverlink.Taxi); err != nil {
		t.Fatal(err)
	}

	second, err := h.svc.Refresh(ctx, usecases.RefreshInput{RefreshToken: first.RefreshToken})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := h.svc.Refresh(ctx, usecases.RefreshInput{RefreshToken: first.RefreshToken}); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("old refresh token reused: %v", err)
	}
	if _, err := h.svc.Authenticate(ctx, first.AccessToken); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("old access token after refresh: %v", err)
	}
	if _, err := h.svc.Authenticate(ctx, second.AccessToken); err != nil {
		t.Fatal(err)
	}
	// Every mode was told to end its session for the old one.
	for line, m := range h.modes {
		if len(m.ended) != 1 || m.ended[0] != session.SessionID {
			t.Fatalf("%s: EndSession calls %v", line, m.ended)
		}
	}
}

func TestLogoutEndsTheSession(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	result := h.signIn(t, "+2348011110007")
	if err := h.svc.Logout(ctx, result.RefreshToken); err != nil {
		t.Fatal(err)
	}
	if _, err := h.svc.Authenticate(ctx, result.AccessToken); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("access token after logout: %v", err)
	}
	if err := h.svc.Logout(ctx, result.RefreshToken); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("second logout: %v", err)
	}
	if err := h.svc.Logout(ctx, "garbage"); statusOf(err) != http.StatusUnauthorized {
		t.Fatalf("garbage token: %v", err)
	}
}

func TestASuspendedDriverCannotRefresh(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	result := h.signIn(t, "+2348011110008")
	if _, err := h.pool.Exec(ctx, `UPDATE drivers SET status = 'suspended' WHERE id = $1`, result.Driver.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := h.svc.Refresh(ctx, usecases.RefreshInput{RefreshToken: result.RefreshToken}); statusOf(err) != http.StatusForbidden {
		t.Fatalf("suspended refresh: %v", err)
	}
}

func TestEnrollJoinsAModeOnce(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	result := h.signIn(t, "+2348011110009")

	view, created, err := h.svc.Enroll(ctx, result.Driver.ID, "dispatch")
	if err != nil || !created || view.ServiceLine != "dispatch" || view.ProviderID == "" {
		t.Fatalf("view=%+v created=%v err=%v", view, created, err)
	}
	again, created, err := h.svc.Enroll(ctx, result.Driver.ID, "dispatch")
	if err != nil || created || again.ProviderID != view.ProviderID {
		t.Fatalf("second enroll: view=%+v created=%v err=%v", again, created, err)
	}
	if h.modes[driverlink.Dispatch].enrolls != 1 {
		t.Fatalf("mode accounts created = %d", h.modes[driverlink.Dispatch].enrolls)
	}
	if _, _, err := h.svc.Enroll(ctx, result.Driver.ID, "boat"); statusOf(err) != http.StatusUnprocessableEntity {
		t.Fatalf("unknown mode: %v", err)
	}

	// The new link is what the identity answers from now on.
	providerID, linked, err := h.svc.ModeAccount(ctx, result.Driver.ID, driverlink.Dispatch)
	if err != nil || !linked || providerID != view.ProviderID {
		t.Fatalf("ModeAccount = %q %v %v", providerID, linked, err)
	}
	driverID, linked, err := h.svc.DriverFor(ctx, driverlink.Dispatch, view.ProviderID)
	if err != nil || !linked || driverID != result.Driver.ID {
		t.Fatalf("DriverFor = %q %v %v", driverID, linked, err)
	}
}

func TestAnAccountLinksToOneDriverOnly(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	a := h.signIn(t, "+2348011110010")
	b := h.signIn(t, "+2348011110011")
	account := h.modes[driverlink.Taxi].add("+2348011110010", "", "")

	outcome, err := h.svc.Link(ctx, a.Driver.ID, driverlink.Taxi, account, "sign_in")
	if err != nil || outcome != usecases.LinkCreated {
		t.Fatalf("first link: %v %v", outcome, err)
	}
	outcome, err = h.svc.Link(ctx, b.Driver.ID, driverlink.Taxi, account, "sign_in")
	if err != nil || outcome != usecases.LinkConflict {
		t.Fatalf("second driver: %v %v", outcome, err)
	}
	other := h.modes[driverlink.Taxi].add("+2348011119999", "", "")
	outcome, err = h.svc.Link(ctx, a.Driver.ID, driverlink.Taxi, other, "sign_in")
	if err != nil || outcome != usecases.LinkConflict {
		t.Fatalf("second account in one mode: %v %v", outcome, err)
	}
	if n := h.count(t, `SELECT count(*) FROM driver_link_conflicts`); n != 2 {
		t.Fatalf("conflicts recorded = %d", n)
	}
	if _, err := h.pool.Exec(ctx, `UPDATE driver_enrollments SET mode_provider_id = $1`, other.ProviderID); err == nil {
		t.Fatal("an enrollment must never be edited")
	}
}

func TestBackfillLinksEveryAccountOnce(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	for i := 0; i < 5; i++ {
		h.modes[driverlink.Taxi].add(fmt.Sprintf("+23480222200%02d", i), "", "")
	}
	h.modes[driverlink.Hauling].add("+2348022220001", "", "") // same person as a taxi account
	h.modes[driverlink.Dispatch].add("", "rider@example.com", "")
	h.modes[driverlink.Dispatch].add("", "", "") // nothing to link by

	reports, err := h.svc.Backfill(ctx)
	if err != nil {
		t.Fatal(err)
	}
	linked, skipped := 0, 0
	for _, r := range reports {
		linked += r.Linked
		skipped += r.Skipped
	}
	if linked != 7 || skipped != 1 {
		t.Fatalf("linked=%d skipped=%d reports=%v", linked, skipped, reports)
	}
	if n := h.count(t, `SELECT count(*) FROM drivers`); n != 6 {
		t.Fatalf("drivers = %d, want 6 (one person has two modes)", n)
	}

	reports, err = h.svc.Backfill(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range reports {
		if r.Linked != 0 || r.Conflicts != 0 {
			t.Fatalf("second run changed something: %v", r)
		}
	}
	if n := h.count(t, `SELECT count(*) FROM driver_outbox`); n != 7 {
		t.Fatalf("outbox rows = %d, want 7", n)
	}
}

func TestLockDriverSerializes(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	release, err := h.svc.LockDriver(ctx, "d-lock")
	if err != nil {
		t.Fatal(err)
	}
	got := make(chan struct{})
	go func() {
		second, err := h.svc.LockDriver(ctx, "d-lock")
		if err == nil {
			second()
		}
		close(got)
	}()
	select {
	case <-got:
		t.Fatal("the second lock was granted while the first was held")
	case <-time.After(200 * time.Millisecond):
	}
	release()
	select {
	case <-got:
	case <-time.After(5 * time.Second):
		t.Fatal("the second lock was never granted")
	}
}
