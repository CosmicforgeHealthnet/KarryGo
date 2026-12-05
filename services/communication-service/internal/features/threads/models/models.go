// Package threadmodels holds the rules for how business events change a
// conversation, as pure functions over plain values. Persistence and CF Meet
// are elsewhere; everything here is decided without I/O so every edge case is
// testable.
package threadmodels

import (
	"time"

	"cosmicforge/logistics/shared/go/commcontract"
)

// Thread states.
const (
	StateOpen   = "OPEN"
	StateClosed = "CLOSED"
	// StatePurged: content deleted from CF Meet. Kept as a tombstone so a late
	// event can never resurrect it.
	StatePurged = "PURGED"
)

// Member states.
const (
	MemberActive  = "ACTIVE"
	MemberRemoved = "REMOVED"
)

// Retention is how long a closed thread stays readable and stored.
type Retention struct {
	// View: participants can still read a closed thread for this long.
	View time.Duration
	// Keep: CF Meet keeps the content this long after close, then it is
	// deleted unless under legal hold. Never shorter than View.
	Keep time.Duration
}

// Thread is one conversation's desired state.
type Thread struct {
	ID                string
	Producer          string
	Kind              string
	SourceRef         string
	Title             string
	State             string
	CloseReason       string
	ClosedAt          *time.Time
	ViewUntil         *time.Time
	PurgeAfter        *time.Time
	LegalHold         bool
	LastSourceVersion int64
	ConversationID    string
}

// Member is one account's place in a thread.
type Member struct {
	Slot        string
	ActorType   string
	ActorID     string
	DisplayName string
	State       string
}

// Key identifies an account.
func (m Member) Key() string { return m.ActorType + ":" + m.ActorID }

// Change is what an event does. The caller persists exactly this.
type Change struct {
	// Ignore: the event is valid but changes nothing (stale, duplicate or the
	// thread is already closed). It is still acknowledged.
	Ignore bool
	// Reason explains Ignore for the event record.
	Reason string
	// Create is set when the thread does not exist yet.
	Create bool
	Thread Thread
	// Members is the complete member list after the change.
	Members []Member
	// Retry: the event cannot be applied yet (a participant change for a
	// thread whose opening has not arrived). The producer redelivers it.
	Retry bool
}

func ignore(reason string) Change { return Change{Ignore: true, Reason: reason} }

// stale reports whether an event at version must be ignored for t.
func stale(t *Thread, version int64) bool { return t != nil && version <= t.LastSourceVersion }

// Opened applies a thread opening. A thread that is already open has its
// participants re-asserted slot by slot; a closed thread never reopens.
func Opened(t *Thread, members []Member, producer string, version int64, ev commcontract.ThreadOpened) Change {
	if stale(t, version) {
		return ignore("STALE_VERSION")
	}
	if t != nil && t.State != StateOpen {
		return ignore("THREAD_CLOSED")
	}
	if t == nil {
		next := Thread{Producer: producer, Kind: ev.Kind, SourceRef: ev.SourceRef, Title: ev.Title, State: StateOpen, LastSourceVersion: version}
		out := make([]Member, 0, len(ev.Participants))
		for _, p := range ev.Participants {
			out = append(out, fromParticipant(p))
		}
		return Change{Create: true, Thread: next, Members: out}
	}
	next := *t
	next.LastSourceVersion = version
	if ev.Title != "" {
		next.Title = ev.Title
	}
	out := members
	for _, p := range ev.Participants {
		out = setSlot(out, p)
	}
	return Change{Thread: next, Members: out}
}

// ParticipantSet puts an account into a slot of an open thread, removing the
// previous holder.
func ParticipantSet(t *Thread, members []Member, version int64, ev commcontract.ParticipantSet) Change {
	if t == nil {
		return Change{Retry: true, Reason: "THREAD_NOT_OPENED"}
	}
	if stale(t, version) {
		return ignore("STALE_VERSION")
	}
	if t.State != StateOpen {
		return ignore("THREAD_CLOSED")
	}
	next := *t
	next.LastSourceVersion = version
	return Change{Thread: next, Members: setSlot(members, ev.Participant)}
}

// ParticipantRemoved empties a slot of an open thread: its holder loses
// access, and the thread waits open for the next one (an opening or a
// participant change fills the slot again).
func ParticipantRemoved(t *Thread, members []Member, version int64, ev commcontract.ParticipantRemoved) Change {
	if t == nil {
		// Never opened: there is no one to remove.
		return ignore("THREAD_NOT_OPENED")
	}
	if stale(t, version) {
		return ignore("STALE_VERSION")
	}
	if t.State != StateOpen {
		return ignore("THREAD_CLOSED")
	}
	next := *t
	next.LastSourceVersion = version
	out := make([]Member, 0, len(members))
	for _, m := range members {
		if m.Slot == ev.Slot && m.State == MemberActive {
			m.State = MemberRemoved
		}
		out = append(out, m)
	}
	return Change{Thread: next, Members: out}
}

// Closed closes a thread for good. A close that arrives before its opening
// creates a closed tombstone, so the late opening is ignored instead of
// starting a chat for a finished order.
func Closed(t *Thread, members []Member, producer string, version int64, ev commcontract.ThreadClosed, now time.Time, r Retention) Change {
	if t != nil && t.State != StateOpen {
		return ignore("THREAD_CLOSED")
	}
	if stale(t, version) {
		return ignore("STALE_VERSION")
	}
	closedAt := now.UTC()
	viewUntil, purgeAfter := closedAt.Add(r.View), closedAt.Add(r.Keep)
	if t == nil {
		return Change{Create: true, Thread: Thread{Producer: producer, Kind: ev.Kind, SourceRef: ev.SourceRef, State: StateClosed,
			CloseReason: ev.Reason, ClosedAt: &closedAt, ViewUntil: &viewUntil, PurgeAfter: &purgeAfter, LastSourceVersion: version}}
	}
	next := *t
	next.State, next.CloseReason = StateClosed, ev.Reason
	next.ClosedAt, next.ViewUntil, next.PurgeAfter = &closedAt, &viewUntil, &purgeAfter
	next.LastSourceVersion = version
	// Members stay: a closed thread is still readable by its last
	// participants until ViewUntil.
	return Change{Thread: next, Members: members}
}

// setSlot makes p the only active holder of its slot. An account that held
// the slot before is reactivated rather than duplicated.
func setSlot(members []Member, p commcontract.Participant) []Member {
	incoming := fromParticipant(p)
	out := make([]Member, 0, len(members)+1)
	found := false
	for _, m := range members {
		switch {
		case m.Key() == incoming.Key():
			m.Slot, m.DisplayName, m.State = incoming.Slot, incoming.DisplayName, MemberActive
			found = true
		case m.Slot == incoming.Slot && m.State == MemberActive:
			m.State = MemberRemoved
		}
		out = append(out, m)
	}
	if !found {
		out = append(out, incoming)
	}
	return out
}

func fromParticipant(p commcontract.Participant) Member {
	name, _ := commcontract.CleanDisplayName(p.DisplayName)
	return Member{Slot: p.Slot, ActorType: p.ActorType, ActorID: p.ActorID, DisplayName: name, State: MemberActive}
}

// Active returns the active member holding slot, if any.
func Active(members []Member, slot string) (Member, bool) {
	for _, m := range members {
		if m.Slot == slot && m.State == MemberActive {
			return m, true
		}
	}
	return Member{}, false
}

// IsActiveMember reports whether the account is an active member.
func IsActiveMember(members []Member, actorType, actorID string) (Member, bool) {
	for _, m := range members {
		if m.ActorType == actorType && m.ActorID == actorID && m.State == MemberActive {
			return m, true
		}
	}
	return Member{}, false
}

// Visible reports whether a participant may still see the thread at now.
func (t Thread) Visible(now time.Time) bool {
	switch t.State {
	case StateOpen:
		return true
	case StateClosed:
		return t.ViewUntil != nil && now.Before(*t.ViewUntil)
	}
	return false
}

// Counterpart returns the other active member of a two-party thread.
func Counterpart(members []Member, actorType, actorID string) (Member, bool) {
	for _, m := range members {
		if m.State == MemberActive && !(m.ActorType == actorType && m.ActorID == actorID) {
			return m, true
		}
	}
	return Member{}, false
}

// ContextRef is the CF Meet context reference of a thread: unique per thread,
// and the same on every retry so CF Meet returns the existing conversation.
func (t Thread) ContextRef() string { return t.ID }

// SyncBackoff is the wait before sync attempt n (1-based): 5s doubling, capped
// at 10 minutes.
func SyncBackoff(attempt int) time.Duration {
	d := 5 * time.Second
	for i := 1; i < attempt && d < 10*time.Minute; i++ {
		d *= 2
	}
	if d > 10*time.Minute {
		d = 10 * time.Minute
	}
	return d
}
