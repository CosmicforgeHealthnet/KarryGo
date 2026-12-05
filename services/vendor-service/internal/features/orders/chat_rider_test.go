package orders

import (
	"context"
	"errors"
	"testing"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

type riderScopes map[string]bool // staff id -> holds the rider permission

func (r riderScopes) ResolveScope(_ context.Context, staffID, permission string) (Scope, error) {
	if permission != PermRiderExecute || !r[staffID] {
		return Scope{}, nil
	}
	return Scope{BranchIDs: []string{"br_lekki"}}, nil
}

type recordingChat struct {
	fakeChat
	threadsFor [][2]string
}

func (f *recordingChat) Threads(_ context.Context, actorType, actorID string) ([]commcontract.Thread, error) {
	f.threadsFor = append(f.threadsFor, [2]string{actorType, actorID})
	return nil, f.err
}

func riderChatService(chat ChatClient) *Service {
	return &Service{
		enabled: true,
		scopes:  riderScopes{"staff_rider": true},
		chat:    chat,
		chatRiderName: func(_ context.Context, business string) (string, error) {
			if business != "biz_mama" {
				return "", ErrForbidden
			}
			return riderDisplayName("Mama Put"), nil
		},
	}
}

func TestRiderChatActsAsTheRiderThemselves(t *testing.T) {
	chat := &recordingChat{}
	svc := riderChatService(chat)
	rider := Actor{StaffID: "staff_rider", VendorID: "biz_mama"}
	if _, err := svc.RiderChatSession(context.Background(), rider); err != nil {
		t.Fatal(err)
	}
	got := chat.sessions[0]
	if got.ActorType != commcontract.ActorVendorRider || got.ActorID != "staff_rider" || got.DisplayName != "Mama Put rider" {
		t.Fatalf("session request: %+v", got)
	}
	if _, err := svc.RiderChatThreads(context.Background(), rider); err != nil {
		t.Fatal(err)
	}
	if chat.threadsFor[0] != [2]string{commcontract.ActorVendorRider, "staff_rider"} {
		t.Fatalf("threads asked for %v", chat.threadsFor)
	}
	if _, err := svc.RiderChatCall(context.Background(), rider, " t1 ", "e1", "k1"); err != nil {
		t.Fatal(err)
	}
	if c := chat.calls[0]; c.ActorType != commcontract.ActorVendorRider || c.ActorID != "staff_rider" {
		t.Fatalf("call request: %+v", c)
	}
}

func TestRiderChatRefusesNonRiders(t *testing.T) {
	for name, actor := range map[string]Actor{
		"staff without the rider role": {StaffID: "staff_cashier", VendorID: "biz_mama"},
		"rider of an unknown business": {StaffID: "staff_rider", VendorID: "biz_other"},
		"no staff id":                  {VendorID: "biz_mama"},
	} {
		chat := &recordingChat{}
		svc := riderChatService(chat)
		_, err := svc.RiderChatSession(context.Background(), actor)
		var app *apperrors.Error
		if !errors.As(riderChatHTTPError(err), &app) || app.Status != 403 {
			t.Errorf("%s: %v", name, err)
		}
		if len(chat.sessions) != 0 {
			t.Errorf("%s: reached communication-service", name)
		}
	}
	if riderDisplayName("") != "Rider" {
		t.Fatal("empty business name")
	}
}
