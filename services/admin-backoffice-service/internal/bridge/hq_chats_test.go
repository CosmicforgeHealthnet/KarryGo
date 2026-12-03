package bridge

import (
	"context"
	"encoding/json"
	"errors"
	"testing"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/features/hqops"
	"cosmicforge/logistics/services/admin-backoffice-service/internal/security"
	"cosmicforge/logistics/shared/go/commcontract"
)

type fakeChats struct {
	agents  []commcontract.SupportAgent
	threads []string
	minutes int
	err     error
}

func (f *fakeChats) note(a commcontract.SupportAgent, thread string) {
	f.agents, f.threads = append(f.agents, a), append(f.threads, thread)
}

func (f *fakeChats) SupportThreads(_ context.Context, a commcontract.SupportAgent, ref string) (json.RawMessage, error) {
	f.note(a, ref)
	return json.RawMessage(`{"threads":[]}`), f.err
}
func (f *fakeChats) SupportMessages(_ context.Context, a commcontract.SupportAgent, thread string, _ int64, _ int) (json.RawMessage, error) {
	f.note(a, thread)
	return json.RawMessage(`{"messages":[]}`), f.err
}
func (f *fakeChats) SupportAttachment(_ context.Context, a commcontract.SupportAgent, thread, _ string) (json.RawMessage, error) {
	f.note(a, thread)
	return json.RawMessage(`{}`), f.err
}
func (f *fakeChats) SupportJoin(_ context.Context, a commcontract.SupportAgent, thread string, minutes int) (json.RawMessage, error) {
	f.note(a, thread)
	f.minutes = minutes
	return json.RawMessage(`{}`), f.err
}
func (f *fakeChats) SupportLeave(_ context.Context, a commcontract.SupportAgent, thread string) error {
	f.note(a, thread)
	return f.err
}
func (f *fakeChats) SupportLegalHold(_ context.Context, a commcontract.SupportAgent, thread string, _ bool) error {
	f.note(a, thread)
	return f.err
}

const chatThread = "6f1c2b0e-0000-4000-8000-000000000001"

func chatBridge(chats SupportChats) *Bridge {
	return &Bridge{hqOps: &hqops.Service{}, hqFlags: HQFlags{SupportChats: true}, supportChats: chats}
}

func TestHQSupportChatsActForVerifiedStaffOnly(t *testing.T) {
	hold := true
	chats := &fakeChats{}
	b := chatBridge(chats)
	staff := security.Claims{Subject: "hq_staff_7"}
	ctx := context.Background()
	cases := []struct {
		id, path string
		in       hqBody
	}{
		{"hq.chats.find", "/hq/support/chats/lookups", hqBody{CaseReference: "case_42", Reference: "vord_1"}},
		{"hq.chats.read", "/hq/support/chats/" + chatThread + "/transcripts", hqBody{CaseReference: "case_42", Limit: 50}},
		{"hq.chats.file", "/hq/support/chats/" + chatThread + "/files", hqBody{CaseReference: "case_42", AttachmentID: "6f1c2b0e-0000-4000-8000-000000000009"}},
		{"hq.chats.join", "/hq/support/chats/" + chatThread + "/joins", hqBody{CaseReference: "case_42", Minutes: 30}},
		{"hq.chats.leave", "/hq/support/chats/" + chatThread + "/leaves", hqBody{CaseReference: "case_42"}},
		{"hq.chats.hold", "/hq/support/chats/" + chatThread + "/legal-holds", hqBody{CaseReference: "case_42", Hold: &hold}},
	}
	for _, c := range cases {
		if _, status, code := b.hqChat(ctx, c.id, c.path, staff, c.in); code != "" {
			t.Fatalf("%s: %d %s", c.id, status, code)
		}
	}
	for i, a := range chats.agents {
		// The agent is always the verified subject, never anything the request names.
		if a.ID != "hq_staff_7" || a.CaseRef != "case_42" || a.FirstName != "" {
			t.Fatalf("call %d acted as %+v", i, a)
		}
		if i > 0 && chats.threads[i] != chatThread {
			t.Fatalf("call %d reached thread %q", i, chats.threads[i])
		}
	}
	if chats.minutes != 30 {
		t.Fatalf("join minutes %d", chats.minutes)
	}
}

func TestHQSupportChatsRefuseBadRequests(t *testing.T) {
	chats := &fakeChats{}
	b := chatBridge(chats)
	staff := security.Claims{Subject: "hq_staff_7"}
	ctx := context.Background()
	bad := []struct {
		name, id, path string
		in             hqBody
	}{
		{"no case", "hq.chats.find", "/hq/support/chats/lookups", hqBody{Reference: "vord_1"}},
		{"no reference", "hq.chats.find", "/hq/support/chats/lookups", hqBody{CaseReference: "case_42"}},
		{"thread not a uuid", "hq.chats.read", "/hq/support/chats/not-a-uuid/transcripts", hqBody{CaseReference: "case_42"}},
		{"page too large", "hq.chats.read", "/hq/support/chats/" + chatThread + "/transcripts", hqBody{CaseReference: "case_42", Limit: 101}},
		{"file not a uuid", "hq.chats.file", "/hq/support/chats/" + chatThread + "/files", hqBody{CaseReference: "case_42", AttachmentID: "x"}},
		{"join too long", "hq.chats.join", "/hq/support/chats/" + chatThread + "/joins", hqBody{CaseReference: "case_42", Minutes: 241}},
		{"hold not said", "hq.chats.hold", "/hq/support/chats/" + chatThread + "/legal-holds", hqBody{CaseReference: "case_42"}},
	}
	for _, c := range bad {
		if _, status, code := b.hqChat(ctx, c.id, c.path, staff, c.in); status != 400 || code == "" {
			t.Errorf("%s: %d %s", c.name, status, code)
		}
	}
	if len(chats.agents) != 0 {
		t.Fatal("a refused request reached communication-service")
	}
}

func TestHQSupportChatsMapOwnerRefusalsAndNeedTheFlag(t *testing.T) {
	staff := security.Claims{Subject: "hq_staff_7"}
	for refusal, want := range map[error]int{
		&commcontract.Error{Status: 404}: 404,
		&commcontract.Error{Status: 409}: 409,
		&commcontract.Error{Status: 403}: 503,
		errors.New("network"):            503,
	} {
		b := chatBridge(&fakeChats{err: refusal})
		if _, status, _ := b.hqChat(context.Background(), "hq.chats.leave", "/hq/support/chats/"+chatThread+"/leaves", staff, hqBody{CaseReference: "case_42"}); status != want {
			t.Errorf("%v: status %d, want %d", refusal, status, want)
		}
	}
	off := &Bridge{hqOps: &hqops.Service{}}
	if off.ConfigureSupportChats(&fakeChats{}) == nil {
		t.Fatal("support chats configured without the HQ flag")
	}
	if off.hqEnabled("hq.chats.find") {
		t.Fatal("support chats enabled without configuration")
	}
}
