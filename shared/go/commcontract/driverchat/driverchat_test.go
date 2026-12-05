package driverchat

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

type fakeClient struct {
	sessions []commcontract.SessionRequest
	threads  [][2]string
}

func (f *fakeClient) IssueSession(_ context.Context, r commcontract.SessionRequest) (commcontract.Session, error) {
	f.sessions = append(f.sessions, r)
	return commcontract.Session{UserToken: "cfut_t", UserID: "u1"}, nil
}
func (f *fakeClient) Threads(_ context.Context, actorType, actorID string) ([]commcontract.Thread, error) {
	f.threads = append(f.threads, [2]string{actorType, actorID})
	return []commcontract.Thread{{ThreadID: "t1", Kind: commcontract.KindCustomerDriver, SourceRef: "b1:d1", State: "OPEN",
		Counterpart: &commcontract.Counterpart{Slot: "customer", DisplayName: "Ada"}, CounterpartUserID: "u_ada"}}, nil
}
func (f *fakeClient) PlaceCall(context.Context, string, commcontract.CallRequest) (commcontract.CallResult, error) {
	return commcontract.CallResult{CallID: "c1"}, nil
}
func (f *fakeClient) EndCall(context.Context, string, commcontract.EndCallRequest) error { return nil }

func router(s *Service, driver, session string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(httpx.ErrorHandler())
	Register(r.Group("/chat"), s, func(*gin.Context) (string, string, bool) { return driver, session, true })
	return r
}

func do(r http.Handler, method, path, body string) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	r.ServeHTTP(w, req)
	return w
}

func TestDriverActsAsThemselvesWithFirstNameOnly(t *testing.T) {
	client := &fakeClient{}
	s := &Service{Client: client, ActorType: commcontract.ActorTaxi, Admit: func(_ context.Context, id, session string) (string, error) {
		if id != "d1" || session != "s1" {
			t.Fatalf("admit got %s %s", id, session)
		}
		return "Tunde Bakare", nil
	}}
	r := router(s, "d1", "s1")
	if w := do(r, "POST", "/chat/session", `{}`); w.Code != 201 || w.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("session: %d %s", w.Code, w.Body)
	}
	if got := client.sessions[0]; got.ActorType != commcontract.ActorTaxi || got.ActorID != "d1" || got.DisplayName != "Tunde" {
		t.Fatalf("session request: %+v", got)
	}
	w := do(r, "GET", "/chat/threads", "")
	var out struct {
		Data struct {
			Threads []map[string]any `json:"threads"`
		} `json:"data"`
	}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil || len(out.Data.Threads) != 1 {
		t.Fatalf("threads: %d %s", w.Code, w.Body)
	}
	row := out.Data.Threads[0]
	if row["reference"] != "b1:d1" || row["counterpart_name"] != "Ada" || row["counterpart_user_id"] != "u_ada" {
		t.Fatalf("row: %v", row)
	}
}

func TestRefusedDriversNeverReachTheChatService(t *testing.T) {
	client := &fakeClient{}
	s := &Service{Client: client, ActorType: commcontract.ActorTaxi, Admit: func(context.Context, string, string) (string, error) {
		return "", apperrors.Forbidden("Chat is not available on this account.", nil)
	}}
	r := router(s, "d1", "s1")
	for _, path := range []string{"/chat/session", "/chat/threads"} {
		method := "POST"
		if path == "/chat/threads" {
			method = "GET"
		}
		if w := do(r, method, path, `{}`); w.Code != 403 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	if len(client.sessions)+len(client.threads) != 0 {
		t.Fatal("a refused driver reached communication-service")
	}
	if w := do(router(&Service{}, "d1", "s1"), "POST", "/chat/session", `{}`); w.Code != 503 {
		t.Fatalf("chat off: %d", w.Code)
	}
	if FirstName("") != "Your driver" || FirstName("08031234567") != "Your driver" {
		t.Fatal("first name fallback")
	}
}
