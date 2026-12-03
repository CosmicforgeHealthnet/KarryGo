package chat

import (
	"context"
	"errors"
	"net/http"
	"testing"
	"time"

	authmodels "cosmicforge/logistics/services/customer-service/internal/features/auth/models"
	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

var now = time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)

type sessions map[string]authmodels.RefreshSession

func (s sessions) GetByID(_ context.Context, id string) (authmodels.RefreshSession, error) {
	if v, ok := s[id]; ok {
		return v, nil
	}
	return authmodels.RefreshSession{}, errors.New("not found")
}

type customers map[string]profilemodels.Customer

func (c customers) GetByID(_ context.Context, id string) (profilemodels.Customer, error) {
	if v, ok := c[id]; ok {
		return v, nil
	}
	return profilemodels.Customer{}, errors.New("not found")
}

type standing map[string]bool

func (s standing) LoginBlocked(_ context.Context, id string) (bool, error) { return s[id], nil }

type client struct {
	sessions []commcontract.SessionRequest
	err      error
}

func (c *client) IssueSession(_ context.Context, r commcontract.SessionRequest) (commcontract.Session, error) {
	c.sessions = append(c.sessions, r)
	return commcontract.Session{UserToken: "cfut_sbx_t"}, c.err
}
func (c *client) Threads(context.Context, string, string) ([]commcontract.Thread, error) {
	return nil, c.err
}
func (c *client) PlaceCall(context.Context, string, commcontract.CallRequest) (commcontract.CallResult, error) {
	return commcontract.CallResult{}, c.err
}
func (c *client) EndCall(context.Context, string, commcontract.EndCallRequest) error { return c.err }

func str(s string) *string { return &s }

func service(cl *client) *Service {
	revoked := now.Add(-time.Minute)
	return &Service{
		Client: cl,
		Now:    func() time.Time { return now },
		Sessions: sessions{
			"s_ok":      {ID: "s_ok", CustomerID: "c_ada", ExpiresAt: now.Add(time.Hour)},
			"s_out":     {ID: "s_out", CustomerID: "c_ada", ExpiresAt: now.Add(time.Hour), RevokedAt: &revoked},
			"s_expired": {ID: "s_expired", CustomerID: "c_ada", ExpiresAt: now.Add(-time.Second)},
			"s_bola":    {ID: "s_bola", CustomerID: "c_bola", ExpiresAt: now.Add(time.Hour)},
			"s_gone":    {ID: "s_gone", CustomerID: "c_gone", ExpiresAt: now.Add(time.Hour)},
			"s_blocked": {ID: "s_blocked", CustomerID: "c_blocked", ExpiresAt: now.Add(time.Hour)},
		},
		Customers: customers{
			"c_ada":     {FirstName: str("Ada Grace"), LastName: str("Okafor"), Status: profilemodels.StatusActive},
			"c_bola":    {FirstName: str("  "), Status: profilemodels.StatusActive},
			"c_gone":    {FirstName: str("Gone"), Status: profilemodels.StatusDeleted},
			"c_blocked": {FirstName: str("Blocked"), Status: profilemodels.StatusActive},
		},
		Standing: standing{"c_blocked": true},
	}
}

func status(err error) int {
	var app *apperrors.Error
	if errors.As(err, &app) {
		return app.Status
	}
	return 0
}

func TestOnlyALiveSessionOfAnActiveAccountGetsChat(t *testing.T) {
	cases := map[string]struct {
		customer, session string
		want              int
	}{
		"signed out":             {"c_ada", "s_out", 401},
		"expired session":        {"c_ada", "s_expired", 401},
		"someone else's session": {"c_ada", "s_bola", 401},
		"unknown session":        {"c_ada", "s_nope", 401},
		"deleted account":        {"c_gone", "s_gone", 401},
		"blocked by an admin":    {"c_blocked", "s_blocked", 403},
	}
	for name, c := range cases {
		cl := &client{}
		if _, err := service(cl).session(context.Background(), c.customer, c.session); status(err) != c.want {
			t.Errorf("%s: %v, want %d", name, err, c.want)
		}
		if len(cl.sessions) != 0 {
			t.Errorf("%s: a refused customer reached communication-service", name)
		}
	}
}

func TestTheOtherSideSeesTheFirstNameOnly(t *testing.T) {
	cl := &client{}
	if _, err := service(cl).session(context.Background(), "c_ada", "s_ok"); err != nil {
		t.Fatal(err)
	}
	got := cl.sessions[0]
	if got.ActorType != commcontract.ActorCustomer || got.ActorID != "c_ada" || got.DisplayName != "Ada" {
		t.Fatalf("request %+v", got)
	}
	for in, want := range map[string]string{"Ada": "Ada", "  ": "Customer", "": "Customer", "08031234567": "Customer", "ada@x.com": "Customer"} {
		if got := displayName(str(in)); got != want {
			t.Errorf("%q = %q, want %q", in, got, want)
		}
	}
	if displayName(nil) != "Customer" {
		t.Fatal("nil name")
	}
}

func TestChatOffAndServiceRefusals(t *testing.T) {
	if _, err := (&Service{}).session(context.Background(), "c_ada", "s_ok"); status(err) != 503 {
		t.Fatalf("chat off: %v", err)
	}
	// communication-service refusing Customer Service is a configuration fault.
	if err := httpError(&commcontract.Error{Status: http.StatusForbidden, Code: "FORBIDDEN", Message: "This service may not call this endpoint."}); status(err) != 503 {
		t.Fatalf("service refusal: %v", err)
	}
	if err := httpError(&commcontract.Error{Status: 409, Code: "CONFLICT", Message: "This chat has ended."}); status(err) != 409 {
		t.Fatalf("conflict: %v", err)
	}
	if err := httpError(commcontract.ErrNotConfigured); status(err) != 503 {
		t.Fatalf("not configured: %v", err)
	}
}
