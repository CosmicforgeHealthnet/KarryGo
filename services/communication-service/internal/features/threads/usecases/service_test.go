package threadusecases

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/database"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/outbox"
)

type rig struct {
	svc   *Service
	store *fakeStore
	cf    *fakeCF
	inbox *fakeInbox
	now   time.Time
	n     int
}

func newRig(t *testing.T) *rig {
	t.Helper()
	r := &rig{store: newFakeStore(), cf: newFakeCF(), inbox: newFakeInbox(), now: time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)}
	r.svc = NewService(Options{
		Tx:          func(ctx context.Context, fn func(q database.Querier) error) error { return fn(nil) },
		Store:       r.store,
		Inbox:       r.inbox,
		CFMeet:      r.cf,
		Retention:   threadmodels.Retention{View: 30 * 24 * time.Hour, Keep: 90 * 24 * time.Hour},
		ActorOwners: DefaultActorOwners(),
		Now:         func() time.Time { return r.now },
	})
	return r
}

func (r *rig) event(t *testing.T, producer, eventType string, version int64, payload any) (string, error) {
	t.Helper()
	r.n++
	env, err := outbox.NewEnvelope(producer, eventType, "order", "o1", version, payload)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(env)
	return r.svc.HandleEvent(context.Background(), producer, raw)
}

func vendorOpened() commcontract.ThreadOpened {
	return commcontract.ThreadOpened{Kind: commcontract.KindCustomerVendor, SourceRef: "vord_1", Title: "Order #1", Participants: []commcontract.Participant{
		{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"},
		{Slot: commcontract.SlotVendor, ActorType: commcontract.ActorVendorBranch, ActorID: "br_1", DisplayName: "Mama Put - Lekki"},
	}}
}

func riderOpened() commcontract.ThreadOpened {
	return commcontract.ThreadOpened{Kind: commcontract.KindCustomerRider, SourceRef: "del_1", Participants: []commcontract.Participant{
		{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"},
		{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "rid_1", DisplayName: "Tunde"},
	}}
}

func (r *rig) only(t *testing.T) *fakeThread {
	t.Helper()
	if len(r.store.threads) != 1 {
		t.Fatalf("want 1 thread, have %d", len(r.store.threads))
	}
	for _, ft := range r.store.threads {
		return ft
	}
	return nil
}

func (r *rig) sync(t *testing.T) {
	t.Helper()
	if _, err := r.svc.SyncPass(context.Background(), 50); err != nil {
		t.Fatal(err)
	}
	for _, ft := range r.store.threads {
		if ft.lastSyncError != "" {
			t.Fatalf("sync failed: %s", ft.lastSyncError)
		}
	}
}

func (r *rig) user(actorType, actorID string) string {
	return r.cf.users[commcontract.ExternalID(actorType, actorID)]
}

func status(err error) int {
	var app *apperrors.Error
	if errors.As(err, &app) {
		return app.Status
	}
	return 0
}

// ---- events ----

func TestOpeningAVendorChatCreatesItOnCFMeet(t *testing.T) {
	r := newRig(t)
	if out, err := r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened()); err != nil || out != OutcomeApplied {
		t.Fatalf("open: %s %v", out, err)
	}
	r.sync(t)
	ft := r.only(t)
	conv := r.cf.convs[ft.t.ConversationID]
	if conv == nil {
		t.Fatal("no CF Meet conversation")
	}
	system := r.user(systemActorType, systemActorID)
	if conv.owner != system {
		t.Fatal("the Karryam system account must own every conversation")
	}
	for _, u := range []string{system, r.user(commcontract.ActorCustomer, "cus_1"), r.user(commcontract.ActorVendorBranch, "br_1")} {
		if !conv.members[u] {
			t.Fatalf("member %s missing", u)
		}
	}
	if len(conv.members) != 3 {
		t.Fatalf("%d members, want customer, vendor and system", len(conv.members))
	}
}

func TestAProducerCannotPoseAsAnotherService(t *testing.T) {
	r := newRig(t)
	env, _ := outbox.NewEnvelope("vendor-service", commcontract.EventThreadOpened, "order", "o1", 1, vendorOpened())
	raw, _ := json.Marshal(env)
	if _, err := r.svc.HandleEvent(context.Background(), "driver-taxi-service", raw); status(err) != 403 {
		t.Fatalf("spoofed producer: %v", err)
	}
	if len(r.store.threads) != 0 {
		t.Fatal("spoofed event created a thread")
	}
}

func TestAProducerCanOnlyDriveItsOwnKinds(t *testing.T) {
	r := newRig(t)
	out, err := r.event(t, "driver-taxi-service", commcontract.EventThreadOpened, 1, vendorOpened())
	if err != nil || out != OutcomeRejected {
		t.Fatalf("taxi opened a vendor chat: %s %v", out, err)
	}
	if len(r.store.threads) != 0 {
		t.Fatal("thread created")
	}
}

func TestMalformedEventsAreRejectedNotRetried(t *testing.T) {
	r := newRig(t)
	bad := vendorOpened()
	bad.Participants[0].DisplayName = "Ada 08031234567"
	for name, run := range map[string]func() (string, error){
		"phone in name": func() (string, error) { return r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, bad) },
		"no version": func() (string, error) {
			return r.event(t, "vendor-service", commcontract.EventThreadOpened, 0, vendorOpened())
		},
		"unknown type": func() (string, error) {
			return r.event(t, "vendor-service", "communication.thread.reopened.v1", 1, vendorOpened())
		},
		"unknown field": func() (string, error) {
			return r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, map[string]any{"kind": commcontract.KindCustomerVendor, "sourceRef": "x", "phone": "0803"})
		},
	} {
		out, err := run()
		if err != nil || out != OutcomeRejected {
			t.Errorf("%s: %s %v", name, out, err)
		}
	}
	if len(r.store.threads) != 0 {
		t.Fatal("a rejected event changed state")
	}
}

func TestARedeliveredEventIsAppliedOnce(t *testing.T) {
	r := newRig(t)
	env, _ := outbox.NewEnvelope("vendor-service", commcontract.EventThreadOpened, "order", "o1", 1, vendorOpened())
	raw, _ := json.Marshal(env)
	if out, _ := r.svc.HandleEvent(context.Background(), "vendor-service", raw); out != OutcomeApplied {
		t.Fatal("first delivery not applied")
	}
	if out, err := r.svc.HandleEvent(context.Background(), "vendor-service", raw); err != nil || out != OutcomeDuplicate {
		t.Fatalf("redelivery: %s %v", out, err)
	}
	if r.only(t).desired != 1 {
		t.Fatal("redelivery changed the thread")
	}
}

func TestAChangeBeforeTheOpeningIsRetried(t *testing.T) {
	r := newRig(t)
	_, err := r.event(t, "driver-dispatch-delivery-service", commcontract.EventParticipantSet, 2, commcontract.ParticipantSet{
		Kind: commcontract.KindCustomerRider, SourceRef: "del_1",
		Participant: commcontract.Participant{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "rid_2", DisplayName: "Sola"},
	})
	if status(err) != 503 {
		t.Fatalf("want 503 so the relay retries, got %v", err)
	}
}

// ---- rider replacement ----

func TestAReplacedRiderLosesTheChatAndTheCall(t *testing.T) {
	r := newRig(t)
	r.event(t, "driver-dispatch-delivery-service", commcontract.EventThreadOpened, 1, riderOpened())
	r.sync(t)
	ft := r.only(t)
	r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"})
	call, err := r.svc.PlaceCall(context.Background(), "driver-dispatch-delivery-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorDispatch, ActorID: "rid_1",
		EndpointID: "11111111-1111-4111-8111-111111111111", RequestKey: "k1"})
	if err != nil {
		t.Fatalf("rider 1 call: %v", err)
	}

	if out, err := r.event(t, "driver-dispatch-delivery-service", commcontract.EventParticipantSet, 2, commcontract.ParticipantSet{
		Kind: commcontract.KindCustomerRider, SourceRef: "del_1",
		Participant: commcontract.Participant{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "rid_2", DisplayName: "Sola"},
	}); err != nil || out != OutcomeApplied {
		t.Fatalf("swap: %s %v", out, err)
	}
	r.sync(t)
	conv := r.cf.convs[ft.t.ConversationID]
	if conv.members[r.user(commcontract.ActorDispatch, "rid_1")] {
		t.Fatal("old rider still in the conversation")
	}
	if !conv.members[r.user(commcontract.ActorDispatch, "rid_2")] {
		t.Fatal("new rider not added")
	}
	if len(r.cf.stopped) != 1 || r.cf.stopped[0] != call.CallID {
		t.Fatalf("old rider's call not ended: %v", r.cf.stopped)
	}
	if _, err := r.svc.PlaceCall(context.Background(), "driver-dispatch-delivery-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorDispatch, ActorID: "rid_1",
		EndpointID: "11111111-1111-4111-8111-111111111111", RequestKey: "k2"}); status(err) != 404 {
		t.Fatalf("old rider placed a call: %v", err)
	}
	threads, _ := r.svc.ListThreads(context.Background(), "driver-dispatch-delivery-service", commcontract.ActorDispatch, "rid_1")
	if len(threads) != 0 {
		t.Fatal("old rider still lists the chat")
	}
}

// ---- close and retention ----

func TestClosingEndsCallsAndLeavesReadOnlyHistory(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.sync(t)
	ft := r.only(t)
	r.svc.IssueSession(context.Background(), "vendor-service", SessionRequest{ActorType: commcontract.ActorVendorBranch, ActorID: "br_1", DisplayName: "Mama Put - Lekki", OperatorRef: "staff_7"})
	call, err := r.svc.PlaceCall(context.Background(), "vendor-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorVendorBranch, ActorID: "br_1", OperatorRef: "staff_7",
		EndpointID: "22222222-2222-4222-8222-222222222222", RequestKey: "k"})
	if err != nil {
		t.Fatal(err)
	}

	r.event(t, "vendor-service", commcontract.EventThreadClosed, 2, commcontract.ThreadClosed{Kind: commcontract.KindCustomerVendor, SourceRef: "vord_1", Reason: commcontract.CloseCompleted})
	r.sync(t)
	conv := r.cf.convs[ft.t.ConversationID]
	if conv.state != "CLOSED" {
		t.Fatalf("conversation state %s", conv.state)
	}
	if len(r.cf.stopped) != 1 || r.cf.stopped[0] != call.CallID {
		t.Fatal("call not ended on close")
	}
	if !conv.members[r.user(commcontract.ActorCustomer, "cus_1")] {
		t.Fatal("customer lost read access at close")
	}
	if _, err := r.svc.PlaceCall(context.Background(), "vendor-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorVendorBranch, ActorID: "br_1",
		EndpointID: "22222222-2222-4222-8222-222222222222", RequestKey: "k3"}); status(err) != 409 {
		t.Fatalf("call on a closed chat: %v", err)
	}
	threads, _ := r.svc.ListThreads(context.Background(), "customer-service", commcontract.ActorCustomer, "cus_1")
	if len(threads) != 1 || threads[0].CanMessage || threads[0].CanCall || threads[0].Other.DisplayName != "Mama Put - Lekki" {
		t.Fatalf("customer view after close: %+v", threads)
	}

	// Day 30: participants are removed; only the system account remains.
	r.now = r.now.Add(30 * 24 * time.Hour)
	if n, _ := r.svc.RetentionPass(context.Background(), 50); n != 1 {
		t.Fatalf("expired %d", n)
	}
	r.sync(t)
	if len(conv.members) != 1 || !conv.members[r.user(systemActorType, systemActorID)] {
		t.Fatalf("after 30 days members = %v", conv.members)
	}
	threads, _ = r.svc.ListThreads(context.Background(), "customer-service", commcontract.ActorCustomer, "cus_1")
	if len(threads) != 0 {
		t.Fatal("chat still listed after 30 days")
	}

	// Day 90: deleted.
	r.now = r.now.Add(60 * 24 * time.Hour)
	if n, err := r.svc.PurgePass(context.Background(), 50); err != nil || n != 1 {
		t.Fatalf("purge %d %v", n, err)
	}
	if conv.state != "DELETED" || ft.t.State != threadmodels.StatePurged {
		t.Fatalf("after 90 days: conv %s thread %s", conv.state, ft.t.State)
	}
	if out, _ := r.event(t, "vendor-service", commcontract.EventThreadOpened, 9, vendorOpened()); out != OutcomeIgnored {
		t.Fatalf("a purged chat was reopened: %s", out)
	}
}

func TestLegalHoldBlocksDeletion(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.sync(t)
	r.event(t, "vendor-service", commcontract.EventThreadClosed, 2, commcontract.ThreadClosed{Kind: commcontract.KindCustomerVendor, SourceRef: "vord_1", Reason: commcontract.CloseCancelled})
	r.sync(t)
	ft := r.only(t)
	ft.t.LegalHold = true
	r.now = r.now.Add(91 * 24 * time.Hour)
	if n, _ := r.svc.PurgePass(context.Background(), 50); n != 0 || r.cf.convs[ft.t.ConversationID].state == "DELETED" {
		t.Fatal("held chat deleted")
	}
}

func TestCloseBeforeSyncNeverCreatesAConversation(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.event(t, "vendor-service", commcontract.EventThreadClosed, 2, commcontract.ThreadClosed{Kind: commcontract.KindCustomerVendor, SourceRef: "vord_1", Reason: commcontract.CloseCancelled})
	r.sync(t)
	if len(r.cf.convs) != 0 {
		t.Fatal("a chat was created for an order cancelled before it synced")
	}
}

// ---- sessions and calls ----

func TestSessionsOnlyForAccountsTheCallerOwns(t *testing.T) {
	r := newRig(t)
	cases := map[string]struct {
		caller string
		req    SessionRequest
		want   int
	}{
		"vendor-service for a customer": {"vendor-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"}, 403},
		"anyone for the system account": {"customer-service", SessionRequest{ActorType: systemActorType, ActorID: systemActorID, DisplayName: "Karryam"}, 403},
		"unknown caller":                {"pricing-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"}, 403},
		"phone as name":                 {"customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "08031234567"}, 400},
		"bad id":                        {"customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "../x", DisplayName: "Ada"}, 400},
	}
	for name, c := range cases {
		if _, err := r.svc.IssueSession(context.Background(), c.caller, c.req); status(err) != c.want {
			t.Errorf("%s: got %v, want %d", name, err, c.want)
		}
	}
	if len(r.store.log) != 0 {
		t.Fatal("refused requests were logged as issued sessions")
	}
}

func TestSessionIsIssuedAndAudited(t *testing.T) {
	r := newRig(t)
	s, err := r.svc.IssueSession(context.Background(), "vendor-service", SessionRequest{ActorType: commcontract.ActorVendorBranch, ActorID: "br_1", DisplayName: "Mama Put - Lekki", OperatorRef: "staff_7"})
	if err != nil || s.UserToken == "" || s.UserID == "" {
		t.Fatalf("session: %+v %v", s, err)
	}
	if len(r.store.log) != 1 || r.store.log[0].Action != "SESSION_ISSUED" || r.store.log[0].OperatorRef != "staff_7" {
		t.Fatalf("audit: %+v", r.store.log)
	}
	again, _ := r.svc.IssueSession(context.Background(), "vendor-service", SessionRequest{ActorType: commcontract.ActorVendorBranch, ActorID: "br_1", DisplayName: "Mama Put - Lekki"})
	if again.UserID != s.UserID {
		t.Fatal("the same account got a second CF Meet user")
	}
}

func TestCFMeetOutageGivesAFriendlyRetry(t *testing.T) {
	r := newRig(t)
	r.cf.fail = &cfmeet.APIError{Status: 500, Code: "INTERNAL"}
	if _, err := r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"}); status(err) != 503 {
		t.Fatalf("outage: %v", err)
	}
}

func TestStrangersCannotCall(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.sync(t)
	ft := r.only(t)
	req := CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorCustomer, ActorID: "cus_999", EndpointID: "33333333-3333-4333-8333-333333333333", RequestKey: "k"}
	if _, err := r.svc.PlaceCall(context.Background(), "customer-service", req); status(err) != 404 {
		t.Fatalf("stranger call: %v", err)
	}
	req.ThreadID = "99999999-9999-4999-8999-999999999999"
	req.ActorID = "cus_1"
	if _, err := r.svc.PlaceCall(context.Background(), "customer-service", req); status(err) != 404 {
		t.Fatalf("unknown thread: %v", err)
	}
	req.ThreadID = ft.t.ID
	if _, err := r.svc.PlaceCall(context.Background(), "vendor-service", req); status(err) != 403 {
		t.Fatalf("vendor-service calling as a customer: %v", err)
	}
}

func TestCallsCannotStartBeforeTheChatExistsOnCFMeet(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	ft := r.only(t)
	if _, err := r.svc.PlaceCall(context.Background(), "customer-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorCustomer, ActorID: "cus_1",
		EndpointID: "33333333-3333-4333-8333-333333333333", RequestKey: "k"}); status(err) != 503 {
		t.Fatalf("call before sync: %v", err)
	}
}

func TestOnlyTheAccountsOwnServiceNamesIt(t *testing.T) {
	r := newRig(t)
	opened := vendorOpened()
	opened.Participants[0].DisplayName = "Customer"
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, opened)
	r.sync(t)
	// The customer opens chat from the customer app: customer-service names them.
	if _, err := r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"}); err != nil {
		t.Fatal(err)
	}
	// A later vendor event still says "Customer"; it must not undo the real name.
	again := vendorOpened()
	again.Participants[0].DisplayName = "Customer"
	again.Title = "Order #1 (updated)"
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 2, again)
	threads, err := r.svc.ListThreads(context.Background(), "vendor-service", commcontract.ActorVendorBranch, "br_1")
	if err != nil || len(threads) != 1 {
		t.Fatalf("vendor threads: %+v %v", threads, err)
	}
	if got := threads[0].Other.DisplayName; got != "Ada" {
		t.Fatalf("vendor sees the customer as %q, want Ada", got)
	}
	// vendor-service owns the branch's name, so its rename does apply.
	renamed := vendorOpened()
	renamed.Participants[1].DisplayName = "Mama Put - Ikeja"
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 3, renamed)
	threads, _ = r.svc.ListThreads(context.Background(), "customer-service", commcontract.ActorCustomer, "cus_1")
	if got := threads[0].Other.DisplayName; got != "Mama Put - Ikeja" {
		t.Fatalf("customer sees the vendor as %q", got)
	}
}

func TestOnlySomeoneOnTheCallCanEndIt(t *testing.T) {
	r := newRig(t)
	r.event(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.sync(t)
	ft := r.only(t)
	r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"})
	call, err := r.svc.PlaceCall(context.Background(), "vendor-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorVendorBranch, ActorID: "br_1",
		EndpointID: "22222222-2222-4222-8222-222222222222", RequestKey: "k"})
	if err != nil {
		t.Fatal(err)
	}
	end := func(caller, actorType, actorID, callID string) error {
		return r.svc.EndCall(context.Background(), caller, EndCallRequest{CallID: callID, ActorType: actorType, ActorID: actorID})
	}
	if err := end("customer-service", commcontract.ActorCustomer, "cus_9", call.CallID); status(err) != 404 {
		t.Fatalf("a stranger ended the call: %v", err)
	}
	if err := end("customer-service", commcontract.ActorCustomer, "cus_1", "99999999-9999-4999-8999-999999999999"); status(err) != 404 {
		t.Fatalf("unknown call: %v", err)
	}
	if err := end("vendor-service", commcontract.ActorCustomer, "cus_1", call.CallID); status(err) != 403 {
		t.Fatalf("vendor-service ended a call as the customer: %v", err)
	}
	if err := end("customer-service", commcontract.ActorCustomer, "cus_1", call.CallID); err != nil {
		t.Fatalf("customer hang-up: %v", err)
	}
	if len(r.cf.stopped) != 1 || r.cf.stopped[0] != call.CallID {
		t.Fatalf("CF Meet call not stopped: %v", r.cf.stopped)
	}
	if err := end("vendor-service", commcontract.ActorVendorBranch, "br_1", call.CallID); status(err) != 404 {
		t.Fatalf("ending an ended call: %v", err)
	}
	logged := false
	for _, a := range r.store.log {
		logged = logged || a.Action == "CALL_ENDED"
	}
	if !logged {
		t.Fatal("hang-up not audited")
	}
}

// A call CF Meet placed but this service could not record is stopped at
// once: otherwise closing the thread could never end it.
func TestAnUnrecordedCallIsStopped(t *testing.T) {
	r := newRig(t)
	r.event(t, "driver-dispatch-delivery-service", commcontract.EventThreadOpened, 1, riderOpened())
	r.sync(t)
	ft := r.only(t)
	r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"})
	r.store.insertFail = errors.New("database down")
	_, err := r.svc.PlaceCall(context.Background(), "driver-dispatch-delivery-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorDispatch, ActorID: "rid_1",
		EndpointID: "11111111-1111-4111-8111-111111111111", RequestKey: "k1"})
	if err == nil {
		t.Fatal("the call was reported placed though it was not recorded")
	}
	if len(r.cf.stopped) != 1 {
		t.Fatalf("the unrecorded call was not stopped: %v", r.cf.stopped)
	}
}

func TestASuspendedAccountIsCutOffAtOnce(t *testing.T) {
	r := newRig(t)
	r.event(t, "driver-dispatch-delivery-service", commcontract.EventThreadOpened, 1, riderOpened())
	r.sync(t)
	ft := r.only(t)
	r.svc.IssueSession(context.Background(), "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"})
	call, err := r.svc.PlaceCall(context.Background(), "driver-dispatch-delivery-service", CallRequest{ThreadID: ft.t.ID, ActorType: commcontract.ActorDispatch, ActorID: "rid_1",
		EndpointID: "11111111-1111-4111-8111-111111111111", RequestKey: "k1"})
	if err != nil {
		t.Fatal(err)
	}
	if err := r.svc.RevokeAccess(context.Background(), "customer-service", commcontract.ActorDispatch, "rid_1", "SUSPENDED"); status(err) != 403 {
		t.Fatalf("another service revoked a rider: %v", err)
	}
	if err := r.svc.RevokeAccess(context.Background(), "driver-dispatch-delivery-service", commcontract.ActorDispatch, "rid_1", "SUSPENDED"); err != nil {
		t.Fatal(err)
	}
	if len(r.cf.revoked) != 1 || r.cf.revoked[0] != r.user(commcontract.ActorDispatch, "rid_1") {
		t.Fatalf("sessions not revoked: %v", r.cf.revoked)
	}
	if len(r.cf.stopped) != 1 || r.cf.stopped[0] != call.CallID {
		t.Fatalf("the live call was not ended: %v", r.cf.stopped)
	}
	if err := r.svc.RevokeAccess(context.Background(), "driver-dispatch-delivery-service", commcontract.ActorDispatch, "never_chatted", "SUSPENDED"); err != nil {
		t.Fatalf("an account that never chatted: %v", err)
	}
}
