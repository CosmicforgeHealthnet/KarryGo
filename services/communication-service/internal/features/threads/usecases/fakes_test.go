package threadusecases

import (
	"context"
	"fmt"
	"sort"
	"sync"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/database"
	"cosmicforge/logistics/services/communication-service/internal/events"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
)

// ---- store ----

type fakeThread struct {
	t               threadmodels.Thread
	members         []threadmodels.Member
	desired, synced int64
	viewExpired     bool
	lastSyncError   string
}

type fakeStore struct {
	mu         sync.Mutex
	threads    map[string]*fakeThread
	identities map[string]*threadrepositories.Identity
	calls      map[string]threadrepositories.CallRecord
	ended      map[string]bool
	log        []threadrepositories.Access
	seq        int
	// insertFail makes recording a call fail.
	insertFail error
}

func newFakeStore() *fakeStore {
	return &fakeStore{threads: map[string]*fakeThread{}, identities: map[string]*threadrepositories.Identity{},
		calls: map[string]threadrepositories.CallRecord{}, ended: map[string]bool{}}
}

func idKey(t, id string) string { return t + ":" + id }

func (f *fakeStore) byKey(producer, kind, ref string) *fakeThread {
	for _, ft := range f.threads {
		if ft.t.Producer == producer && ft.t.Kind == kind && ft.t.SourceRef == ref {
			return ft
		}
	}
	return nil
}

func (f *fakeStore) LockThreadByKey(_ context.Context, _ database.Querier, producer, kind, ref string) (*threadmodels.Thread, []threadmodels.Member, error) {
	ft := f.byKey(producer, kind, ref)
	if ft == nil {
		return nil, nil, nil
	}
	t := ft.t
	return &t, append([]threadmodels.Member(nil), ft.members...), nil
}

func (f *fakeStore) LockOpenThread(_ context.Context, _ database.Querier, id string) (threadmodels.Thread, []threadmodels.Member, error) {
	ft, ok := f.threads[id]
	if !ok {
		return threadmodels.Thread{}, nil, threadrepositories.ErrNotFound
	}
	return ft.t, append([]threadmodels.Member(nil), ft.members...), nil
}

func (f *fakeStore) Thread(_ context.Context, _ database.Querier, id string) (threadmodels.Thread, error) {
	ft, ok := f.threads[id]
	if !ok {
		return threadmodels.Thread{}, threadrepositories.ErrNotFound
	}
	return ft.t, nil
}

func (f *fakeStore) Members(_ context.Context, _ database.Querier, id string) ([]threadmodels.Member, error) {
	if ft, ok := f.threads[id]; ok {
		return append([]threadmodels.Member(nil), ft.members...), nil
	}
	return nil, nil
}

func (f *fakeStore) Save(_ context.Context, _ database.Querier, c threadmodels.Change, ownsName func(string) bool) (string, error) {
	for _, m := range c.Members {
		existing, ok := f.identities[idKey(m.ActorType, m.ActorID)]
		switch {
		case !ok:
			f.identities[idKey(m.ActorType, m.ActorID)] = &threadrepositories.Identity{ActorType: m.ActorType, ActorID: m.ActorID, DisplayName: m.DisplayName}
		case ownsName(m.ActorType):
			existing.DisplayName = m.DisplayName
		}
	}
	if c.Create {
		f.seq++
		c.Thread.ID = fmt.Sprintf("00000000-0000-0000-0000-%012d", f.seq)
		f.threads[c.Thread.ID] = &fakeThread{t: c.Thread, members: c.Members, desired: 1}
		return c.Thread.ID, nil
	}
	ft := f.threads[c.Thread.ID]
	conv := ft.t.ConversationID
	ft.t, ft.members = c.Thread, c.Members
	ft.t.ConversationID = conv
	ft.desired++
	return c.Thread.ID, nil
}

func (f *fakeStore) EnsureIdentity(_ context.Context, _ database.Querier, t, id, name string) error {
	if existing, ok := f.identities[idKey(t, id)]; ok {
		existing.DisplayName = name
		return nil
	}
	f.identities[idKey(t, id)] = &threadrepositories.Identity{ActorType: t, ActorID: id, DisplayName: name}
	return nil
}

func (f *fakeStore) SetIdentityPhoto(_ context.Context, _ database.Querier, t, id, photo string) error {
	if existing, ok := f.identities[idKey(t, id)]; ok {
		existing.PhotoURL = photo
	}
	return nil
}

func (f *fakeStore) Identity(_ context.Context, _ database.Querier, t, id string) (threadrepositories.Identity, error) {
	if i, ok := f.identities[idKey(t, id)]; ok {
		return *i, nil
	}
	return threadrepositories.Identity{}, threadrepositories.ErrNotFound
}

func (f *fakeStore) SetCFMeetUser(_ context.Context, _ database.Querier, t, id, user string) error {
	i := f.identities[idKey(t, id)]
	if i.CFMeetUserID != "" && i.CFMeetUserID != user {
		return fmt.Errorf("relinked")
	}
	i.CFMeetUserID = user
	return nil
}

func (f *fakeStore) ClaimDue(_ context.Context, _ database.Querier, limit int, _ time.Duration) ([]threadrepositories.Due, error) {
	var out []threadrepositories.Due
	ids := make([]string, 0, len(f.threads))
	for id := range f.threads {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		if ft := f.threads[id]; ft.desired > ft.synced && len(out) < limit {
			out = append(out, threadrepositories.Due{ThreadID: id, Generation: ft.desired, Attempts: 1})
		}
	}
	return out, nil
}

func (f *fakeStore) MarkSynced(_ context.Context, _ database.Querier, id string, gen int64) error {
	ft := f.threads[id]
	if gen > ft.synced {
		ft.synced = gen
	}
	ft.lastSyncError = ""
	return nil
}

func (f *fakeStore) MarkSyncFailed(_ context.Context, _ database.Querier, id string, _ time.Duration, code string) error {
	f.threads[id].lastSyncError = code
	return nil
}

func (f *fakeStore) SetConversation(_ context.Context, _ database.Querier, id, conv string) error {
	f.threads[id].t.ConversationID = conv
	return nil
}

func (f *fakeStore) MarkPurged(_ context.Context, _ database.Querier, id string) error {
	ft := f.threads[id]
	if ft.t.LegalHold {
		return nil
	}
	ft.t.State, ft.members = threadmodels.StatePurged, nil
	return nil
}

func (f *fakeStore) ExpireViews(_ context.Context, _ database.Querier, now time.Time, _ int) (int64, error) {
	var n int64
	for _, ft := range f.threads {
		if ft.t.State == threadmodels.StateClosed && !ft.viewExpired && !now.Before(*ft.t.ViewUntil) {
			ft.viewExpired = true
			ft.desired++
			n++
		}
	}
	return n, nil
}

func (f *fakeStore) DuePurges(_ context.Context, _ database.Querier, now time.Time, _ int) ([]threadmodels.Thread, error) {
	var out []threadmodels.Thread
	for _, ft := range f.threads {
		if ft.t.State == threadmodels.StateClosed && !ft.t.LegalHold && !now.Before(*ft.t.PurgeAfter) {
			out = append(out, ft.t)
		}
	}
	return out, nil
}

func (f *fakeStore) ViewExpired(_ context.Context, _ database.Querier, id string) (bool, error) {
	return f.threads[id].viewExpired, nil
}

func (f *fakeStore) ThreadsFor(_ context.Context, _ database.Querier, t, id string, now time.Time, _ int) ([]threadmodels.Thread, error) {
	var out []threadmodels.Thread
	for _, ft := range f.threads {
		if _, ok := threadmodels.IsActiveMember(ft.members, t, id); ok && ft.t.ConversationID != "" && ft.t.Visible(now) {
			out = append(out, ft.t)
		}
	}
	return out, nil
}

func (f *fakeStore) InsertCall(_ context.Context, _ database.Querier, callID, threadID string, caller, callee threadmodels.Member) error {
	if f.insertFail != nil {
		return f.insertFail
	}
	f.calls[callID] = threadrepositories.CallRecord{ID: callID, CallerType: caller.ActorType, CallerID: caller.ActorID, CalleeType: callee.ActorType, CalleeID: callee.ActorID}
	_ = threadID
	return nil
}

func (f *fakeStore) ActiveCalls(_ context.Context, _ database.Querier, _ string) ([]threadrepositories.CallRecord, error) {
	var out []threadrepositories.CallRecord
	for id, c := range f.calls {
		if !f.ended[id] {
			out = append(out, c)
		}
	}
	return out, nil
}

func (f *fakeStore) ActiveCall(_ context.Context, _ database.Querier, id string) (threadrepositories.CallRecord, string, error) {
	c, ok := f.calls[id]
	if !ok || f.ended[id] {
		return c, "", threadrepositories.ErrNotFound
	}
	return c, "thread", nil
}

func (f *fakeStore) ActiveCallsFor(_ context.Context, _ database.Querier, actorType, actorID string) ([]threadrepositories.CallRecord, error) {
	var out []threadrepositories.CallRecord
	for id, c := range f.calls {
		if !f.ended[id] && c.Involves(actorType, actorID) {
			out = append(out, c)
		}
	}
	return out, nil
}

func (f *fakeStore) MarkCallEnded(_ context.Context, _ database.Querier, id string) error {
	f.ended[id] = true
	return nil
}

func (f *fakeStore) Log(_ context.Context, _ database.Querier, a threadrepositories.Access) error {
	f.log = append(f.log, a)
	return nil
}

// ---- inbox ----

type fakeInbox struct {
	done   map[string]string
	hashes map[string]string
}

func newFakeInbox() *fakeInbox {
	return &fakeInbox{done: map[string]string{}, hashes: map[string]string{}}
}

func (i *fakeInbox) Begin(_ context.Context, _ database.Querier, id, _, _ string, payload []byte) error {
	h := events.HashPayload(payload)
	if prev, ok := i.hashes[id]; ok && prev != h {
		return events.ErrPayloadMismatch
	}
	i.hashes[id] = h
	if s := i.done[id]; s == "PROCESSED" || s == "REJECTED" {
		return events.ErrDuplicateEvent
	}
	return nil
}
func (i *fakeInbox) MarkProcessed(_ context.Context, _ database.Querier, id string) error {
	i.done[id] = "PROCESSED"
	return nil
}
func (i *fakeInbox) MarkRejected(_ context.Context, _ database.Querier, id, _ string) error {
	i.done[id] = "REJECTED"
	return nil
}
func (i *fakeInbox) MarkFailed(context.Context, string, string, string, []byte, string) {}

// ---- CF Meet ----

type fakeConv struct {
	owner   string
	members map[string]bool
	state   string
	version int64
}

type fakeCF struct {
	users   map[string]string // external id -> user id
	convs   map[string]*fakeConv
	byRef   map[string]string
	calls   map[string]*cfmeet.Call
	stopped []string
	revoked []string
	fail    error
	n       int
}

func newFakeCF() *fakeCF {
	return &fakeCF{users: map[string]string{}, convs: map[string]*fakeConv{}, byRef: map[string]string{}, calls: map[string]*cfmeet.Call{}}
}

func (c *fakeCF) id(prefix string) string {
	c.n++
	return fmt.Sprintf("%08x-0000-4000-8000-%012d", len(prefix), c.n)
}

func (c *fakeCF) EnsureUser(_ context.Context, ext, name string) (cfmeet.User, error) {
	if c.fail != nil {
		return cfmeet.User{}, c.fail
	}
	if id, ok := c.users[ext]; ok {
		return cfmeet.User{ID: id, ExternalID: ext, DisplayName: name}, nil
	}
	id := c.id("user")
	c.users[ext] = id
	return cfmeet.User{ID: id, ExternalID: ext, DisplayName: name}, nil
}

func (c *fakeCF) RevokeSessions(_ context.Context, userID string) error {
	if c.fail != nil {
		return c.fail
	}
	c.revoked = append(c.revoked, userID)
	return nil
}

func (c *fakeCF) IssueChatToken(context.Context, string, time.Duration) (cfmeet.UserToken, error) {
	if c.fail != nil {
		return cfmeet.UserToken{}, c.fail
	}
	return cfmeet.UserToken{Token: "cfut_sbx_test", ExpiresAt: time.Now().Add(time.Hour)}, nil
}

func (c *fakeCF) CreateConversation(_ context.Context, owner, ref, _ string, _ time.Duration) (cfmeet.Conversation, error) {
	if c.fail != nil {
		return cfmeet.Conversation{}, c.fail
	}
	if id, ok := c.byRef[ref]; ok {
		return cfmeet.Conversation{ID: id}, nil
	}
	id := c.id("conv")
	c.byRef[ref] = id
	c.convs[id] = &fakeConv{owner: owner, members: map[string]bool{owner: true}, state: "ACTIVE", version: 1}
	return cfmeet.Conversation{ID: id}, nil
}

func (c *fakeCF) GetConversation(_ context.Context, id string) (cfmeet.Conversation, error) {
	if c.fail != nil {
		return cfmeet.Conversation{}, c.fail
	}
	conv, ok := c.convs[id]
	if !ok {
		return cfmeet.Conversation{}, &cfmeet.APIError{Status: 404, Code: "NOT_FOUND"}
	}
	out := cfmeet.Conversation{ID: id, LifecycleState: conv.state, Version: conv.version, OwnerPrincipalID: conv.owner}
	for m := range conv.members {
		// Like CF Meet's summary: current members, principalId and role only.
		out.Members = append(out.Members, cfmeet.Member{PrincipalID: m, Role: "MEMBER"})
	}
	return out, nil
}

func (c *fakeCF) AddMember(_ context.Context, conv, user string) error {
	cv := c.convs[conv]
	if cv.state != "ACTIVE" {
		return &cfmeet.APIError{Status: 409, Code: "CONVERSATION_NOT_ACTIVE"}
	}
	cv.members[user] = true
	cv.version++
	return nil
}

func (c *fakeCF) RemoveMember(_ context.Context, conv, user string) error {
	cv := c.convs[conv]
	delete(cv.members, user)
	cv.version++
	return nil
}

func (c *fakeCF) SetLifecycle(_ context.Context, id string, version int64, state, _ string) (cfmeet.Conversation, error) {
	cv := c.convs[id]
	if version != cv.version {
		return cfmeet.Conversation{}, &cfmeet.APIError{Status: 409, Code: "VERSION_CONFLICT"}
	}
	cv.state = state
	cv.version++
	return cfmeet.Conversation{ID: id, LifecycleState: state, Version: cv.version}, nil
}

func (c *fakeCF) PlaceVoiceCall(_ context.Context, _ string, _ string, _ string, _ string, _ string) (cfmeet.Call, error) {
	if c.fail != nil {
		return cfmeet.Call{}, c.fail
	}
	call := &cfmeet.Call{ID: c.id("call"), State: "RINGING", Kind: "VOICE", Version: 1}
	c.calls[call.ID] = call
	return *call, nil
}

func (c *fakeCF) GetCall(_ context.Context, id string) (cfmeet.Call, error) {
	call, ok := c.calls[id]
	if !ok {
		return cfmeet.Call{}, &cfmeet.APIError{Status: 404}
	}
	return *call, nil
}

func (c *fakeCF) StopCall(_ context.Context, call cfmeet.Call) error {
	c.calls[call.ID].State = "CANCELLED"
	c.stopped = append(c.stopped, call.ID)
	return nil
}
