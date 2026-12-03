package threadusecases

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/database"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
	"cosmicforge/logistics/shared/go/commcontract"
)

// fakeSupport keeps support joins next to the fake threads.
type fakeSupport struct {
	store *fakeStore
	joins map[string]*supportRow // thread:agent
	holds []bool
}

type supportRow struct {
	threadID string
	m        threadrepositories.SupportMember
	left     bool
}

func (f *fakeSupport) bump(threadID string) {
	if ft, ok := f.store.threads[threadID]; ok {
		ft.desired++
	}
}

func (f *fakeSupport) JoinSupport(_ context.Context, _ database.Querier, threadID string, m threadrepositories.SupportMember) error {
	f.joins[threadID+":"+m.AgentID] = &supportRow{threadID: threadID, m: m}
	f.bump(threadID)
	return nil
}

func (f *fakeSupport) LeaveSupport(_ context.Context, _ database.Querier, threadID, agentID string, now time.Time) (bool, error) {
	row, ok := f.joins[threadID+":"+agentID]
	if !ok || row.left || !row.m.ExpiresAt.After(now) {
		return false, nil
	}
	row.left = true
	f.bump(threadID)
	return true, nil
}

func (f *fakeSupport) ActiveSupport(_ context.Context, _ database.Querier, threadID string, now time.Time) ([]threadrepositories.SupportMember, error) {
	var out []threadrepositories.SupportMember
	for _, row := range f.joins {
		if row.threadID == threadID && !row.left && row.m.ExpiresAt.After(now) {
			out = append(out, row.m)
		}
	}
	return out, nil
}

func (f *fakeSupport) SetLegalHold(_ context.Context, _ database.Querier, threadID string, hold bool) (bool, error) {
	f.holds = append(f.holds, hold)
	return threadID != "", nil
}

func (f *fakeSupport) ExpireSupport(_ context.Context, _ database.Querier, now time.Time, _ int) (int64, error) {
	var n int64
	for _, row := range f.joins {
		if !row.left && !row.m.ExpiresAt.After(now) {
			row.left = true
			f.bump(row.threadID)
			n++
		}
	}
	return n, nil
}

func (f *fakeSupport) SupportUsers(_ context.Context, _ database.Querier, threadID string) ([]threadrepositories.SupportUser, error) {
	var out []threadrepositories.SupportUser
	for _, row := range f.joins {
		if row.threadID != threadID {
			continue
		}
		if id, ok := f.store.identities[idKey(commcontract.ActorSupport, row.m.AgentID)]; ok && id.CFMeetUserID != "" {
			out = append(out, threadrepositories.SupportUser{UserID: id.CFMeetUserID, DisplayName: row.m.DisplayName})
		}
	}
	return out, nil
}

func (f *fakeSupport) ThreadsByReference(_ context.Context, _ database.Querier, ref string, _ int) ([]threadmodels.Thread, error) {
	var out []threadmodels.Thread
	for _, ft := range f.store.threads {
		if ft.t.SourceRef == ref || ft.t.SourceRef == "dsp-"+ref {
			out = append(out, ft.t)
		}
	}
	return out, nil
}

// fakeReader serves a conversation's history as the system user.
type fakeReader struct {
	opened   int
	messages []cfmeet.Message
	fail     error
}

func (f *fakeReader) OpenChatDevice(context.Context, string, string) (cfmeet.Device, error) {
	f.opened++
	return cfmeet.Device{ClientToken: "cfct_system", ExpiresAt: time.Date(2026, 11, 30, 13, 0, 0, 0, time.UTC)}, nil
}

func (f *fakeReader) Messages(context.Context, string, string, int64, int) ([]cfmeet.Message, error) {
	return f.messages, f.fail
}

func (f *fakeReader) AttachmentDownload(_ context.Context, _, _, id string) (cfmeet.AttachmentLink, error) {
	link := cfmeet.AttachmentLink{URL: "https://files.example.test/" + id}
	link.ID, link.Kind = id, "IMAGE"
	return link, f.fail
}

type supportRig struct {
	*rig
	support *fakeSupport
	reader  *fakeReader
}

func newSupportRig(t *testing.T) *supportRig {
	t.Helper()
	r := newRig(t)
	sr := &supportRig{rig: r, support: &fakeSupport{store: r.store, joins: map[string]*supportRow{}}, reader: &fakeReader{}}
	r.svc.support, r.svc.reader = sr.support, sr.reader
	if _, err := r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened()); err != nil {
		t.Fatal(err)
	}
	r.sync(t)
	return sr
}

const backOffice = "admin-backoffice-service"

var agent = SupportAgent{ID: "hq_staff_7", FirstName: "Ngozi Okafor", CaseRef: "case_42"}

func (r *supportRig) logged(action string) bool {
	for _, a := range r.store.log {
		if a.Action == action && a.ActorType == commcontract.ActorSupport && a.ActorID == agent.ID && a.Detail["case"] == agent.CaseRef {
			return true
		}
	}
	return false
}

func TestSupportFindsAndReadsAChatWithEveryAccessLogged(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	customer := r.user(commcontract.ActorCustomer, "cus_1")
	r.reader.messages = []cfmeet.Message{
		{ID: "m2", Sequence: 2, SenderID: r.user(commcontract.ActorVendorBranch, "br_1")},
		{ID: "m1", Sequence: 1, SenderID: customer},
		{ID: "m0", Sequence: 0, SenderID: "someone-gone", Lifecycle: "DELETED"},
	}
	r.reader.messages[0].Managed.Text = "On the way"
	r.reader.messages[1].Managed.Text = "Hello"
	r.reader.messages[2].Managed.Text = "secret that was deleted"

	threads, err := r.svc.SupportThreads(context.Background(), backOffice, agent, "vord_1")
	if err != nil || len(threads) != 1 || !threads[0].Readable || !threads[0].Joinable {
		t.Fatalf("find: %+v %v", threads, err)
	}
	if !r.logged("SUPPORT_LOOKUP") {
		t.Fatal("lookup not logged")
	}

	page, err := r.svc.SupportTranscript(context.Background(), backOffice, agent, ft.t.ID, 0, 50)
	if err != nil {
		t.Fatal(err)
	}
	if !r.logged("SUPPORT_READ") {
		t.Fatal("read not logged")
	}
	got := page.Messages
	if got[0].SenderRole != commcontract.SlotVendor || got[0].SenderName != "Mama Put - Lekki" || got[0].Text != "On the way" {
		t.Fatalf("vendor message: %+v", got[0])
	}
	if got[1].SenderRole != commcontract.SlotCustomer || got[1].SenderName != "Ada" {
		t.Fatalf("customer message: %+v", got[1])
	}
	if !got[2].Deleted || got[2].Text != "" || got[2].SenderName != "Former participant" {
		t.Fatalf("a deleted message must not show its text: %+v", got[2])
	}
	if _, err := r.svc.SupportTranscript(context.Background(), backOffice, agent, ft.t.ID, 0, 50); err != nil || r.reader.opened != 1 {
		t.Fatalf("the reading device must be reused: opened %d, %v", r.reader.opened, err)
	}
	if _, err := r.svc.SupportAttachment(context.Background(), backOffice, agent, ft.t.ID, "6f1c2b0e-0000-4000-8000-000000000009"); err != nil || !r.logged("SUPPORT_FILE") {
		t.Fatalf("file: %v", err)
	}
}

func TestSupportCanStillReadAClosedChat(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	if _, err := r.event(t, "vendor-service", commcontract.EventThreadClosed, 2, commcontract.ThreadClosed{Kind: commcontract.KindCustomerVendor, SourceRef: "vord_1", Reason: commcontract.CloseCompleted}); err != nil {
		t.Fatal(err)
	}
	r.sync(t)
	if _, err := r.svc.SupportTranscript(context.Background(), backOffice, agent, ft.t.ID, 0, 50); err != nil {
		t.Fatalf("closed chats stay readable for support: %v", err)
	}
	if _, err := r.svc.SupportJoin(context.Background(), backOffice, agent, ft.t.ID, 0); status(err) != 404 {
		t.Fatalf("support cannot join a closed chat: %v", err)
	}
}

func TestSupportJoinsLabelledAndLeavesOnTime(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	res, err := r.svc.SupportJoin(context.Background(), backOffice, agent, ft.t.ID, 30*time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if res.DisplayName != "Karryam Support · Ngozi" || res.UserToken == "" || !res.Until.Equal(r.now.Add(30*time.Minute)) {
		t.Fatalf("join: %+v", res)
	}
	if !r.logged("SUPPORT_JOINED") {
		t.Fatal("join not logged")
	}
	r.sync(t)
	conv := r.cf.convs[ft.t.ConversationID]
	agentUser := r.user(commcontract.ActorSupport, agent.ID)
	if !conv.members[agentUser] {
		t.Fatal("support was not added to the chat")
	}
	// The participants' own view is unchanged: support is not a counterpart.
	views, err := r.svc.ListThreads(context.Background(), "customer-service", commcontract.ActorCustomer, "cus_1")
	if err != nil || len(views) != 1 || views[0].Other == nil || views[0].Other.Slot != commcontract.SlotVendor {
		t.Fatalf("customer view: %+v %v", views, err)
	}
	if views[0].CounterpartUserID != r.user(commcontract.ActorVendorBranch, "br_1") {
		t.Fatalf("counterpart user: %+v", views[0])
	}
	if len(views[0].Support) != 1 || views[0].Support[0].UserID != agentUser || views[0].Support[0].DisplayName != "Karryam Support · Ngozi" {
		t.Fatalf("the app must be able to label support: %+v", views[0].Support)
	}

	// Time runs out: the join ends and the sync takes support out.
	r.now = r.now.Add(31 * time.Minute)
	if n, err := r.svc.SupportExpiryPass(context.Background(), 50); err != nil || n != 1 {
		t.Fatalf("expiry: %d %v", n, err)
	}
	r.sync(t)
	if conv.members[agentUser] {
		t.Fatal("support stayed in the chat after the join ran out")
	}
}

func TestSupportLeaveRemovesThemAtOnce(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	if _, err := r.svc.SupportJoin(context.Background(), backOffice, agent, ft.t.ID, 0); err != nil {
		t.Fatal(err)
	}
	r.sync(t)
	if err := r.svc.SupportLeave(context.Background(), backOffice, agent, ft.t.ID); err != nil || !r.logged("SUPPORT_LEFT") {
		t.Fatalf("leave: %v", err)
	}
	r.sync(t)
	if r.cf.convs[ft.t.ConversationID].members[r.user(commcontract.ActorSupport, agent.ID)] {
		t.Fatal("support still in the chat after leaving")
	}
	if err := r.svc.SupportLeave(context.Background(), backOffice, agent, ft.t.ID); status(err) != 404 {
		t.Fatalf("leaving twice: %v", err)
	}
}

func TestSupportRulesHold(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	ctx := context.Background()
	if _, err := r.svc.SupportTranscript(ctx, "vendor-service", agent, ft.t.ID, 0, 50); status(err) != 403 {
		t.Fatalf("only the back office acts for support: %v", err)
	}
	noCase := agent
	noCase.CaseRef = ""
	if _, err := r.svc.SupportTranscript(ctx, backOffice, noCase, ft.t.ID, 0, 50); status(err) != 400 {
		t.Fatalf("a case is required: %v", err)
	}
	if _, err := r.svc.SupportJoin(ctx, backOffice, agent, ft.t.ID, 5*time.Hour); status(err) != 400 {
		t.Fatalf("joins are capped: %v", err)
	}
	if _, err := r.svc.IssueSession(ctx, backOffice, SessionRequest{ActorType: commcontract.ActorSupport, ActorID: agent.ID, DisplayName: "x"}); status(err) != 403 {
		t.Fatalf("support never gets a participant session: %v", err)
	}
	if _, err := r.svc.SupportTranscript(ctx, backOffice, agent, "6f1c2b0e-0000-4000-8000-000000000001", 0, 50); status(err) != 404 {
		t.Fatalf("unknown chat: %v", err)
	}
	before := len(r.store.log)
	if _, err := r.svc.SupportTranscript(ctx, "vendor-service", agent, ft.t.ID, 0, 50); err == nil || len(r.store.log) != before {
		t.Fatal("a refused request must not read or log as a read")
	}
	if SupportName("") != "Karryam Support" {
		t.Fatal("support name fallback")
	}
}

func TestSupportLegalHoldIsAudited(t *testing.T) {
	r := newSupportRig(t)
	ft := r.only(t)
	if err := r.svc.SupportLegalHold(context.Background(), backOffice, agent, ft.t.ID, true); err != nil || !r.logged("LEGAL_HOLD_SET") {
		t.Fatalf("hold: %v", err)
	}
	if err := r.svc.SupportLegalHold(context.Background(), backOffice, agent, ft.t.ID, false); err != nil || !r.logged("LEGAL_HOLD_LIFTED") {
		t.Fatalf("lift: %v", err)
	}
	noCase := agent
	noCase.CaseRef = ""
	if err := r.svc.SupportLegalHold(context.Background(), backOffice, noCase, ft.t.ID, true); err == nil {
		t.Fatal("a hold without a case was allowed")
	}
	if err := r.svc.SupportLegalHold(context.Background(), "customer-service", agent, ft.t.ID, true); err == nil {
		t.Fatal("a non-support service set a hold")
	}
}
