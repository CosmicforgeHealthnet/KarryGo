package threadmodels

import (
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/commcontract"
)

var (
	now = time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	ret = Retention{View: 30 * 24 * time.Hour, Keep: 90 * 24 * time.Hour}
)

func riderOpen() commcontract.ThreadOpened {
	return commcontract.ThreadOpened{Kind: commcontract.KindCustomerRider, SourceRef: "d1", Title: "Delivery #1", Participants: []commcontract.Participant{
		{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: "c1", DisplayName: "Ada"},
		{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "r1", DisplayName: "Tunde"},
	}}
}

func rider(id, name string) commcontract.ParticipantSet {
	return commcontract.ParticipantSet{Kind: commcontract.KindCustomerRider, SourceRef: "d1",
		Participant: commcontract.Participant{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: id, DisplayName: name}}
}

func closeEv() commcontract.ThreadClosed {
	return commcontract.ThreadClosed{Kind: commcontract.KindCustomerRider, SourceRef: "d1", Reason: commcontract.CloseCompleted}
}

func open(t *testing.T) (Thread, []Member) {
	t.Helper()
	c := Opened(nil, nil, "dispatch", 1, riderOpen())
	if !c.Create || len(c.Members) != 2 || c.Thread.State != StateOpen {
		t.Fatalf("open: %+v", c)
	}
	return c.Thread, c.Members
}

func activeKeys(ms []Member) map[string]string {
	out := map[string]string{}
	for _, m := range ms {
		if m.State == MemberActive {
			out[m.Slot] = m.ActorID
		}
	}
	return out
}

func TestReplacingTheRiderRemovesTheOldOne(t *testing.T) {
	th, ms := open(t)
	c := ParticipantSet(&th, ms, 2, rider("r2", "Sola"))
	if c.Ignore || c.Retry {
		t.Fatalf("replacement ignored: %+v", c)
	}
	if got := activeKeys(c.Members); got["rider"] != "r2" || got["customer"] != "c1" {
		t.Fatalf("active after swap = %v", got)
	}
	if _, ok := IsActiveMember(c.Members, commcontract.ActorDispatch, "r1"); ok {
		t.Fatal("replaced rider still active")
	}
	if len(c.Members) != 3 {
		t.Fatalf("the old rider must be kept as REMOVED for the record, got %d members", len(c.Members))
	}
}

func TestARiderWhoComesBackIsReactivatedNotDuplicated(t *testing.T) {
	th, ms := open(t)
	c := ParticipantSet(&th, ms, 2, rider("r2", "Sola"))
	th, ms = c.Thread, c.Members
	c = ParticipantSet(&th, ms, 3, rider("r1", "Tunde"))
	if got := activeKeys(c.Members); got["rider"] != "r1" {
		t.Fatalf("active rider = %v", got)
	}
	if len(c.Members) != 3 {
		t.Fatalf("r1 duplicated: %d members", len(c.Members))
	}
}

func TestLateEventsCannotUndoNewerOnes(t *testing.T) {
	th, ms := open(t)
	c := ParticipantSet(&th, ms, 5, rider("r2", "Sola"))
	th, ms = c.Thread, c.Members
	// The older assignment arrives after the newer one.
	if c := ParticipantSet(&th, ms, 4, rider("r1", "Tunde")); !c.Ignore || c.Reason != "STALE_VERSION" {
		t.Fatalf("stale assignment applied: %+v", c)
	}
	// A redelivery of the same version is a no-op too.
	if c := ParticipantSet(&th, ms, 5, rider("r3", "X")); !c.Ignore {
		t.Fatal("same version applied twice")
	}
	if c := Opened(&th, ms, "dispatch", 3, riderOpen()); !c.Ignore {
		t.Fatal("stale re-open applied")
	}
}

func TestClosedIsFinal(t *testing.T) {
	th, ms := open(t)
	c := Closed(&th, ms, "dispatch", 2, closeEv(), now, ret)
	if c.Thread.State != StateClosed || c.Thread.ClosedAt == nil {
		t.Fatalf("not closed: %+v", c.Thread)
	}
	if !c.Thread.ViewUntil.Equal(now.Add(ret.View)) || !c.Thread.PurgeAfter.Equal(now.Add(ret.Keep)) {
		t.Fatal("retention dates wrong")
	}
	th, ms = c.Thread, c.Members
	if len(activeKeys(ms)) != 2 {
		t.Fatal("participants must keep read-only access after close")
	}
	for name, ch := range map[string]Change{
		"re-open with newer version": Opened(&th, ms, "dispatch", 9, riderOpen()),
		"rider swap after close":     ParticipantSet(&th, ms, 9, rider("r2", "Sola")),
		"second close":               Closed(&th, ms, "dispatch", 9, closeEv(), now.Add(time.Hour), ret),
	} {
		if !ch.Ignore || ch.Reason != "THREAD_CLOSED" {
			t.Errorf("%s: %+v", name, ch)
		}
	}
}

func TestCloseBeforeOpenLeavesATombstone(t *testing.T) {
	c := Closed(nil, nil, "dispatch", 2, closeEv(), now, ret)
	if !c.Create || c.Thread.State != StateClosed || len(c.Members) != 0 {
		t.Fatalf("tombstone: %+v", c)
	}
	th := c.Thread
	if late := Opened(&th, nil, "dispatch", 1, riderOpen()); !late.Ignore {
		t.Fatal("late opening started a chat for a finished order")
	}
}

func TestParticipantChangeBeforeOpenIsRetried(t *testing.T) {
	if c := ParticipantSet(nil, nil, 2, rider("r2", "Sola")); !c.Retry {
		t.Fatalf("want retry, got %+v", c)
	}
}

func TestReassertingAnOpenThreadKeepsOneHolderPerSlot(t *testing.T) {
	th, ms := open(t)
	ev := riderOpen()
	ev.Participants[1].ActorID, ev.Participants[1].DisplayName = "r9", "New"
	c := Opened(&th, ms, "dispatch", 2, ev)
	if c.Create || c.Ignore {
		t.Fatalf("re-assert: %+v", c)
	}
	if got := activeKeys(c.Members); got["rider"] != "r9" {
		t.Fatalf("rider = %v", got)
	}
	n := 0
	for _, m := range c.Members {
		if m.Slot == "rider" && m.State == MemberActive {
			n++
		}
	}
	if n != 1 {
		t.Fatalf("%d active riders", n)
	}
}

func TestVisibility(t *testing.T) {
	th, ms := open(t)
	if !th.Visible(now) {
		t.Fatal("open thread hidden")
	}
	c := Closed(&th, ms, "dispatch", 2, closeEv(), now, ret)
	if !c.Thread.Visible(now.Add(29 * 24 * time.Hour)) {
		t.Fatal("closed thread hidden before 30 days")
	}
	if c.Thread.Visible(now.Add(30 * 24 * time.Hour)) {
		t.Fatal("closed thread still visible at 30 days")
	}
	purged := c.Thread
	purged.State = StatePurged
	if purged.Visible(now) {
		t.Fatal("purged thread visible")
	}
}

func TestCounterpart(t *testing.T) {
	_, ms := open(t)
	other, ok := Counterpart(ms, commcontract.ActorCustomer, "c1")
	if !ok || other.ActorID != "r1" {
		t.Fatalf("counterpart = %+v", other)
	}
}

func TestSyncBackoff(t *testing.T) {
	if SyncBackoff(1) != 5*time.Second || SyncBackoff(2) != 10*time.Second {
		t.Fatal("backoff start")
	}
	if SyncBackoff(50) != 10*time.Minute {
		t.Fatal("backoff cap")
	}
}

func TestARiderWhoDropsOutLosesTheChatAndTheNextOneJoins(t *testing.T) {
	th, ms := open(t)
	c := ParticipantRemoved(&th, ms, 2, commcontract.ParticipantRemoved{Kind: th.Kind, SourceRef: th.SourceRef, Slot: "rider"})
	if c.Ignore || c.Retry {
		t.Fatalf("removal ignored: %+v", c)
	}
	if _, ok := IsActiveMember(c.Members, commcontract.ActorDispatch, "r1"); ok {
		t.Fatal("the rider who dropped out is still in the chat")
	}
	if got := activeKeys(c.Members); got["customer"] != "c1" || got["rider"] != "" {
		t.Fatalf("active after removal = %v", got)
	}
	th.LastSourceVersion = 2
	next := ParticipantSet(&th, c.Members, 3, rider("r2", "Sola"))
	if got := activeKeys(next.Members); got["rider"] != "r2" {
		t.Fatalf("the next rider did not join: %v", got)
	}
	if late := ParticipantRemoved(&th, next.Members, 2, commcontract.ParticipantRemoved{Kind: th.Kind, SourceRef: th.SourceRef, Slot: "rider"}); !late.Ignore {
		t.Fatal("a late removal undid a newer rider")
	}
}
