package chat

import (
	"context"
	"errors"
	"net/http"
	"testing"
	"time"

	authmodels "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/models"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

type fakeClient struct {
	sessions []commcontract.SessionRequest
	threads  [][2]string
	calls    []commcontract.CallRequest
}

func (f *fakeClient) IssueSession(_ context.Context, r commcontract.SessionRequest) (commcontract.Session, error) {
	f.sessions = append(f.sessions, r)
	return commcontract.Session{UserToken: "cfut_t", UserID: "u1"}, nil
}
func (f *fakeClient) Threads(_ context.Context, actorType, actorID string) ([]commcontract.Thread, error) {
	f.threads = append(f.threads, [2]string{actorType, actorID})
	return nil, nil
}
func (f *fakeClient) PlaceCall(_ context.Context, _ string, r commcontract.CallRequest) (commcontract.CallResult, error) {
	f.calls = append(f.calls, r)
	return commcontract.CallResult{CallID: "c1"}, nil
}
func (f *fakeClient) EndCall(context.Context, string, commcontract.EndCallRequest) error { return nil }

type sessions map[string]authmodels.Session

func (s sessions) GetByID(_ context.Context, id string) (authmodels.Session, bool, error) {
	v, ok := s[id]
	return v, ok, nil
}

type identities map[string]authmodels.Identity

func (i identities) GetByID(_ context.Context, id string) (authmodels.Identity, bool, error) {
	v, ok := i[id]
	return v, ok, nil
}

var now = time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)

const riderID = "6f1c2b0e-0000-4000-8000-000000000001"

func service(client *fakeClient) *Service {
	revoked := now.Add(-time.Minute)
	return &Service{
		Client: client,
		Sessions: sessions{
			"s_live":    {ID: "s_live", DispatchRiderID: riderID, ExpiresAt: now.Add(time.Hour)},
			"s_revoked": {ID: "s_revoked", DispatchRiderID: riderID, ExpiresAt: now.Add(time.Hour), RevokedAt: &revoked},
			"s_expired": {ID: "s_expired", DispatchRiderID: riderID, ExpiresAt: now.Add(-time.Second)},
			"s_other":   {ID: "s_other", DispatchRiderID: "someone-else", ExpiresAt: now.Add(time.Hour)},
		},
		Identities: identities{riderID: {ID: riderID, Status: authmodels.StatusActive}},
		Names:      func(context.Context, string) (string, error) { return "Bisi Adeyemi", nil },
		Now:        func() time.Time { return now },
	}
}

func TestRiderChatsAsTheDispatchRiderWithFirstNameOnly(t *testing.T) {
	client := &fakeClient{}
	s := service(client)
	if _, err := s.session(context.Background(), riderID, "s_live"); err != nil {
		t.Fatal(err)
	}
	got := client.sessions[0]
	if got.ActorType != commcontract.ActorDispatch || got.ActorID != riderID || got.DisplayName != "Bisi" {
		t.Fatalf("session request: %+v", got)
	}
	if _, err := s.threads(context.Background(), riderID, "s_live"); err != nil || client.threads[0] != [2]string{commcontract.ActorDispatch, riderID} {
		t.Fatalf("threads: %v %v", client.threads, err)
	}
	if _, err := s.call(context.Background(), riderID, "s_live", " t1 ", "e1", "k1"); err != nil || client.calls[0].ActorID != riderID {
		t.Fatalf("call: %+v %v", client.calls, err)
	}
}

func TestRiderChatRefusals(t *testing.T) {
	cases := map[string]struct {
		session string
		status  string
		want    int
	}{
		"signed out":              {"s_revoked", authmodels.StatusActive, http.StatusUnauthorized},
		"session expired":         {"s_expired", authmodels.StatusActive, http.StatusUnauthorized},
		"another rider's session": {"s_other", authmodels.StatusActive, http.StatusUnauthorized},
		"unknown session":         {"s_nope", authmodels.StatusActive, http.StatusUnauthorized},
		"suspended account":       {"s_live", authmodels.StatusSuspended, http.StatusForbidden},
		"deleted account":         {"s_live", authmodels.StatusDeleted, http.StatusUnauthorized},
	}
	for name, c := range cases {
		client := &fakeClient{}
		s := service(client)
		s.Identities = identities{riderID: {ID: riderID, Status: c.status}}
		_, err := s.session(context.Background(), riderID, c.session)
		var app *apperrors.Error
		if !errors.As(err, &app) || app.Status != c.want {
			t.Errorf("%s: %v", name, err)
		}
		if len(client.sessions) != 0 {
			t.Errorf("%s: reached communication-service", name)
		}
	}
	if _, err := (&Service{}).session(context.Background(), riderID, "s_live"); !errors.Is(err, errUnavailable) {
		t.Fatalf("chat off: %v", err)
	}
}

func TestDisplayNameFallsBack(t *testing.T) {
	if displayName("") != "Your rider" || displayName("  Tunde  Bakare ") != "Tunde" {
		t.Fatal("display name")
	}
}
