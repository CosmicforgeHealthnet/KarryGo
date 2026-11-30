package orders

import (
	"context"
	"errors"
	"testing"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

type chatScopes map[string]Scope // staff id -> scope for vendor.orders.manage

func (c chatScopes) ResolveScope(_ context.Context, staffID, permission string) (Scope, error) {
	if permission != PermOrdersManage {
		return Scope{}, nil
	}
	return c[staffID], nil
}

type fakeChat struct {
	sessions []commcontract.SessionRequest
	calls    []commcontract.CallRequest
	err      error
}

func (f *fakeChat) IssueSession(_ context.Context, r commcontract.SessionRequest) (commcontract.Session, error) {
	f.sessions = append(f.sessions, r)
	return commcontract.Session{UserToken: "cfut_sbx_t", UserID: "u1"}, f.err
}
func (f *fakeChat) Threads(context.Context, string, string) ([]commcontract.Thread, error) {
	return []commcontract.Thread{{ThreadID: "t1", SourceRef: "vo_1"}}, f.err
}
func (f *fakeChat) EndCall(context.Context, string, string, commcontract.EndCallRequest) error {
	return f.err
}
func (f *fakeChat) PlaceCall(_ context.Context, _ string, r commcontract.CallRequest) (commcontract.CallResult, error) {
	f.calls = append(f.calls, r)
	return commcontract.CallResult{CallID: "c1"}, f.err
}

func chatService(chat ChatClient) *Service {
	return &Service{
		enabled: true,
		scopes: chatScopes{
			"staff_lekki": {BranchIDs: []string{"br_lekki"}},
			"staff_owner": {Global: true},
		},
		chat: chat,
		chatBranchName: func(_ context.Context, business, branch string) (string, error) {
			if business == "biz_mama" && (branch == "br_lekki" || branch == "br_ikeja") {
				return "Mama Put - " + branch, nil
			}
			return "", ErrForbidden
		},
	}
}

var (
	lekkiStaff = Actor{StaffID: "staff_lekki", VendorID: "biz_mama"}
	owner      = Actor{StaffID: "staff_owner", VendorID: "biz_mama"}
	noPerm     = Actor{StaffID: "staff_none", VendorID: "biz_mama"}
	otherBiz   = Actor{StaffID: "staff_owner", VendorID: "biz_other"}
)

func TestChatSessionIsForTheBranchAndRecordsTheStaff(t *testing.T) {
	chat := &fakeChat{}
	s, err := chatService(chat).ChatSession(context.Background(), lekkiStaff, "br_lekki")
	if err != nil || s.UserToken == "" {
		t.Fatalf("session: %+v %v", s, err)
	}
	got := chat.sessions[0]
	if got.ActorType != commcontract.ActorVendorBranch || got.ActorID != "br_lekki" || got.OperatorRef != "staff_lekki" || got.DisplayName != "Mama Put - br_lekki" {
		t.Fatalf("request: %+v", got)
	}
}

func TestChatIsRefusedOutsideTheStaffScope(t *testing.T) {
	cases := map[string]struct {
		actor  Actor
		branch string
	}{
		"no orders permission":         {noPerm, "br_lekki"},
		"branch outside staff scope":   {lekkiStaff, "br_ikeja"},
		"another business's branch":    {otherBiz, "br_lekki"},
		"unknown branch of the vendor": {owner, "br_nowhere"},
	}
	for name, c := range cases {
		chat := &fakeChat{}
		svc := chatService(chat)
		for op, run := range map[string]func() error{
			"session": func() error { _, err := svc.ChatSession(context.Background(), c.actor, c.branch); return err },
			"threads": func() error { _, err := svc.ChatThreads(context.Background(), c.actor, c.branch); return err },
			"call": func() error {
				_, err := svc.ChatCall(context.Background(), c.actor, c.branch, "t1", "e1", "k1")
				return err
			},
		} {
			if err := run(); !errors.Is(err, ErrForbidden) {
				t.Errorf("%s / %s: %v", name, op, err)
			}
		}
		if len(chat.sessions)+len(chat.calls) != 0 {
			t.Errorf("%s: a refused request reached communication-service", name)
		}
	}
	if _, err := chatService(&fakeChat{}).ChatSession(context.Background(), owner, "br_ikeja"); err != nil {
		t.Fatalf("an owner with global scope was refused: %v", err)
	}
}

func TestChatOffAndBadInput(t *testing.T) {
	svc := chatService(nil)
	svc.chat = nil
	if _, err := svc.ChatSession(context.Background(), owner, "br_lekki"); !errors.Is(err, errChatUnavailable) {
		t.Fatalf("chat off: %v", err)
	}
	if _, err := chatService(&fakeChat{}).ChatSession(context.Background(), owner, " "); err == nil {
		t.Fatal("empty branch accepted")
	}
}

func TestChatErrorsAreSafe(t *testing.T) {
	var app *apperrors.Error
	if err := chatHTTPError(&commcontract.Error{Status: 409, Code: "CONFLICT", Message: "This chat has ended. Contact support if you need help."}); !errors.As(err, &app) || app.Status != 409 || app.Message != "This chat has ended. Contact support if you need help." {
		t.Fatalf("conflict: %v", err)
	}
	// communication-service refusing Vendor Service is our misconfiguration.
	if err := chatHTTPError(&commcontract.Error{Status: 403, Code: "FORBIDDEN", Message: "This service may not call this endpoint."}); !errors.As(err, &app) || app.Status != 503 {
		t.Fatalf("service refusal: %v", err)
	}
	if err := chatHTTPError(ErrForbidden); !errors.As(err, &app) || app.Status != 403 {
		t.Fatalf("staff refusal: %v", err)
	}
}
