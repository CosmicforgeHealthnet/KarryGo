// Package threadusecases is communication-service's business layer: it turns
// domain events into conversation state, issues chat sessions to accounts the
// calling service has already authenticated, places voice calls between the
// participants of one open thread, and keeps CF Meet in step (sync.go).
package threadusecases

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/database"
	"cosmicforge/logistics/services/communication-service/internal/events"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/outbox"
)

// CFMeet is the subset of the CF Meet client the use cases need.
type CFMeet interface {
	EnsureUser(ctx context.Context, externalID, displayName string) (cfmeet.User, error)
	IssueChatToken(ctx context.Context, userID string, ttl time.Duration) (cfmeet.UserToken, error)
	CreateConversation(ctx context.Context, ownerUserID, contextRef, title string, retention time.Duration) (cfmeet.Conversation, error)
	GetConversation(ctx context.Context, id string) (cfmeet.Conversation, error)
	AddMember(ctx context.Context, conversationID, userID string) error
	RemoveMember(ctx context.Context, conversationID, userID string) error
	SetLifecycle(ctx context.Context, id string, version int64, state, reason string) (cfmeet.Conversation, error)
	PlaceVoiceCall(ctx context.Context, requestKey, callerUserID, callerEndpointID, calleeUserID, callerName string) (cfmeet.Call, error)
	GetCall(ctx context.Context, id string) (cfmeet.Call, error)
	StopCall(ctx context.Context, call cfmeet.Call) error
	RevokeSessions(ctx context.Context, userID string) error
}

// Store is the persistence the use cases need.
type Store interface {
	LockThreadByKey(ctx context.Context, q database.Querier, producer, kind, sourceRef string) (*threadmodels.Thread, []threadmodels.Member, error)
	LockOpenThread(ctx context.Context, q database.Querier, id string) (threadmodels.Thread, []threadmodels.Member, error)
	Thread(ctx context.Context, q database.Querier, id string) (threadmodels.Thread, error)
	Members(ctx context.Context, q database.Querier, threadID string) ([]threadmodels.Member, error)
	Save(ctx context.Context, q database.Querier, c threadmodels.Change, ownsName func(actorType string) bool) (string, error)
	EnsureIdentity(ctx context.Context, q database.Querier, actorType, actorID, displayName string) error
	SetIdentityPhoto(ctx context.Context, q database.Querier, actorType, actorID, photoURL string) error
	Identity(ctx context.Context, q database.Querier, actorType, actorID string) (threadrepositories.Identity, error)
	SetCFMeetUser(ctx context.Context, q database.Querier, actorType, actorID, userID string) error
	ClaimDue(ctx context.Context, q database.Querier, limit int, lease time.Duration) ([]threadrepositories.Due, error)
	MarkSynced(ctx context.Context, q database.Querier, threadID string, generation int64) error
	MarkSyncFailed(ctx context.Context, q database.Querier, threadID string, wait time.Duration, code string) error
	SetConversation(ctx context.Context, q database.Querier, threadID, conversationID string) error
	MarkPurged(ctx context.Context, q database.Querier, threadID string) error
	ExpireViews(ctx context.Context, q database.Querier, now time.Time, limit int) (int64, error)
	DuePurges(ctx context.Context, q database.Querier, now time.Time, limit int) ([]threadmodels.Thread, error)
	ViewExpired(ctx context.Context, q database.Querier, threadID string) (bool, error)
	ThreadsFor(ctx context.Context, q database.Querier, actorType, actorID string, now time.Time, limit int) ([]threadmodels.Thread, error)
	InsertCall(ctx context.Context, q database.Querier, callID, threadID string, caller, callee threadmodels.Member) error
	ActiveCalls(ctx context.Context, q database.Querier, threadID string) ([]threadrepositories.CallRecord, error)
	ActiveCall(ctx context.Context, q database.Querier, callID string) (threadrepositories.CallRecord, string, error)
	ActiveCallsFor(ctx context.Context, q database.Querier, actorType, actorID string) ([]threadrepositories.CallRecord, error)
	MarkCallEnded(ctx context.Context, q database.Querier, callID string) error
	Log(ctx context.Context, q database.Querier, a threadrepositories.Access) error
}

// Inbox deduplicates events; see internal/events.
type Inbox interface {
	Begin(ctx context.Context, q database.Querier, eventID, eventType, producer string, payload []byte) error
	MarkProcessed(ctx context.Context, q database.Querier, eventID string) error
	MarkRejected(ctx context.Context, q database.Querier, eventID, code string) error
	MarkFailed(ctx context.Context, eventID, eventType, producer string, payload []byte, code string)
}

// Tx runs fn in one database transaction.
type Tx func(ctx context.Context, fn func(q database.Querier) error) error

// Options wires the service.
type Options struct {
	DB        database.Querier
	Tx        Tx
	Store     Store
	Inbox     Inbox
	CFMeet    CFMeet
	Retention threadmodels.Retention
	// SessionTTL is how long a chat session token lives (CF Meet allows
	// 60s to 24h).
	SessionTTL time.Duration
	// ActorOwners says which calling service may act for which actor types.
	// A service may only ask for sessions, lists and calls of accounts it
	// authenticates itself.
	ActorOwners map[string][]string
	// Support and Reader turn on support access to chats; without them the
	// support routes answer that it is not available.
	Support SupportStore
	Reader  Reader
	Now     func() time.Time
}

// Service is the use-case layer.
type Service struct {
	db        database.Querier
	tx        Tx
	store     Store
	inbox     Inbox
	cf        CFMeet
	retention threadmodels.Retention
	ttl       time.Duration
	owners    map[string]map[string]bool
	now       func() time.Time
	support   SupportStore
	reader    Reader
	// readerCache holds the system user's reading device for support.
	readerCache readerCache
}

// NewService builds the service.
func NewService(o Options) *Service {
	owners := map[string]map[string]bool{}
	for caller, types := range o.ActorOwners {
		owners[caller] = map[string]bool{}
		for _, t := range types {
			owners[caller][t] = true
		}
	}
	now := o.Now
	if now == nil {
		now = time.Now
	}
	ttl := o.SessionTTL
	if ttl < time.Minute || ttl > 24*time.Hour {
		ttl = time.Hour
	}
	return &Service{db: o.DB, tx: o.Tx, store: o.Store, inbox: o.Inbox, cf: o.CFMeet, retention: o.Retention, ttl: ttl, owners: owners, now: now, support: o.Support, reader: o.Reader}
}

// DefaultActorOwners maps each Karryam service to the account types it signs
// in. communication-service never authenticates people itself.
func DefaultActorOwners() map[string][]string {
	return map[string][]string{
		"customer-service":                 {commcontract.ActorCustomer},
		"vendor-service":                   {commcontract.ActorVendorBranch, commcontract.ActorVendorRider},
		"driver-dispatch-delivery-service": {commcontract.ActorDispatch},
		"driver-taxi-service":              {commcontract.ActorTaxi},
		"driver-hauling-service":           {commcontract.ActorTruck},
		"fleet-partner-service":            {commcontract.ActorFleetManager},
		// The admin back office authenticates HQ support staff.
		"admin-backoffice-service": {commcontract.ActorSupport},
	}
}

// mayActFor reports whether caller may act for a participant of this type.
// Support is never a participant: it has its own routes (support.go).
func (s *Service) mayActFor(caller, actorType string) bool {
	return actorType != commcontract.ActorSupport && s.owners[caller][actorType]
}

// maySupport reports whether caller may act for support agents.
func (s *Service) maySupport(caller string) bool { return s.owners[caller][commcontract.ActorSupport] }

// Event outcomes.
const (
	OutcomeApplied   = "APPLIED"
	OutcomeIgnored   = "IGNORED"
	OutcomeDuplicate = "DUPLICATE"
	OutcomeRejected  = "REJECTED"
)

// errRetryLater makes the producer's relay redeliver the event.
var errRetryLater = apperrors.Unavailable("This event cannot be applied yet; it will be retried.", nil)

type rejection struct{ code string }

func (r rejection) Error() string { return r.code }

// HandleEvent applies one relayed outbox event from caller. The signed caller
// must be the envelope's producer, and a producer may only drive the thread
// kinds the contract gives it.
func (s *Service) HandleEvent(ctx context.Context, caller string, raw []byte) (string, error) {
	var env outbox.Envelope
	if err := json.Unmarshal(raw, &env); err != nil || env.EventID == "" || env.EventType == "" {
		return "", apperrors.BadRequest("The event envelope is malformed.", err)
	}
	if env.Producer != caller {
		return "", apperrors.Forbidden("The event's producer is not the calling service.", nil)
	}
	outcome := ""
	err := s.tx(ctx, func(q database.Querier) error {
		if err := s.inbox.Begin(ctx, q, env.EventID, env.EventType, caller, raw); err != nil {
			return err
		}
		result, err := s.apply(ctx, q, caller, env)
		var rej rejection
		if errors.As(err, &rej) {
			outcome = OutcomeRejected
			return s.inbox.MarkRejected(ctx, q, env.EventID, rej.code)
		}
		if err != nil {
			return err
		}
		outcome = result
		return s.inbox.MarkProcessed(ctx, q, env.EventID)
	})
	switch {
	case errors.Is(err, events.ErrDuplicateEvent):
		return OutcomeDuplicate, nil
	case errors.Is(err, events.ErrPayloadMismatch):
		return "", apperrors.Conflict("This event id was already used for a different event.", nil)
	case err != nil:
		s.inbox.MarkFailed(ctx, env.EventID, env.EventType, caller, raw, failureCode(err))
		if errors.Is(err, errRetryLater) {
			return "", errRetryLater
		}
		return "", apperrors.Unavailable("The event could not be applied; it will be retried.", err)
	}
	return outcome, nil
}

func failureCode(err error) string {
	if errors.Is(err, errRetryLater) {
		return "THREAD_NOT_OPENED"
	}
	return "APPLY_FAILED"
}

func (s *Service) apply(ctx context.Context, q database.Querier, producer string, env outbox.Envelope) (string, error) {
	if env.AggregateVersion < 1 {
		return "", rejection{"VERSION_REQUIRED"}
	}
	var (
		spec      commcontract.KindSpec
		kind, ref string
		decide    func(*threadmodels.Thread, []threadmodels.Member) threadmodels.Change
	)
	switch env.EventType {
	case commcontract.EventThreadOpened:
		var ev commcontract.ThreadOpened
		if err := strictDecode(env.Payload, &ev); err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		sp, err := ev.Validate()
		if err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		spec, kind, ref = sp, ev.Kind, ev.SourceRef
		decide = func(t *threadmodels.Thread, m []threadmodels.Member) threadmodels.Change {
			return threadmodels.Opened(t, m, producer, env.AggregateVersion, ev)
		}
	case commcontract.EventParticipantSet:
		var ev commcontract.ParticipantSet
		if err := strictDecode(env.Payload, &ev); err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		sp, err := ev.Validate()
		if err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		spec, kind, ref = sp, ev.Kind, ev.SourceRef
		decide = func(t *threadmodels.Thread, m []threadmodels.Member) threadmodels.Change {
			return threadmodels.ParticipantSet(t, m, env.AggregateVersion, ev)
		}
	case commcontract.EventParticipantRemoved:
		var ev commcontract.ParticipantRemoved
		if err := strictDecode(env.Payload, &ev); err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		sp, err := ev.Validate()
		if err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		spec, kind, ref = sp, ev.Kind, ev.SourceRef
		decide = func(t *threadmodels.Thread, m []threadmodels.Member) threadmodels.Change {
			return threadmodels.ParticipantRemoved(t, m, env.AggregateVersion, ev)
		}
	case commcontract.EventThreadClosed:
		var ev commcontract.ThreadClosed
		if err := strictDecode(env.Payload, &ev); err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		sp, err := ev.Validate()
		if err != nil {
			return "", rejection{"PAYLOAD_INVALID"}
		}
		spec, kind, ref = sp, ev.Kind, ev.SourceRef
		now := s.now()
		decide = func(t *threadmodels.Thread, m []threadmodels.Member) threadmodels.Change {
			return threadmodels.Closed(t, m, producer, env.AggregateVersion, ev, now, s.retention)
		}
	default:
		return "", rejection{"EVENT_TYPE_UNKNOWN"}
	}
	if !spec.MayProduce(producer) {
		return "", rejection{"KIND_NOT_ALLOWED_FOR_PRODUCER"}
	}
	thread, members, err := s.store.LockThreadByKey(ctx, q, producer, kind, ref)
	if err != nil {
		return "", err
	}
	change := decide(thread, members)
	switch {
	case change.Retry:
		return "", errRetryLater
	case change.Ignore:
		return OutcomeIgnored, nil
	}
	if _, err := s.store.Save(ctx, q, change, func(actorType string) bool { return s.mayActFor(producer, actorType) }); err != nil {
		return "", err
	}
	return OutcomeApplied, nil
}

// strictDecode refuses unknown fields so a producer typo is caught as a
// rejected event instead of silently dropping data.
func strictDecode(raw []byte, out any) error {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	return dec.Decode(out)
}

// ---- sessions ----

// SessionRequest asks for a chat session for an account the caller has just
// authenticated.
type SessionRequest struct {
	ActorType   string
	ActorID     string
	DisplayName string
	// OperatorRef names the person behind a shared account (the staff member
	// using a branch's chat). Recorded, never shown to the other side.
	OperatorRef string
	// PhotoURL is the account's photo or logo for the other side's app.
	PhotoURL string
}

// Session is what the app needs to open CF Meet chat and calls.
type Session struct {
	UserToken string    `json:"userToken"`
	ExpiresAt time.Time `json:"expiresAt"`
	UserID    string    `json:"userId"`
}

// IssueSession mints a CF Meet user token for an account. The token only
// reaches conversations the account is a member of, so it grants nothing the
// thread rules do not.
func (s *Service) IssueSession(ctx context.Context, caller string, r SessionRequest) (Session, error) {
	if !s.mayActFor(caller, r.ActorType) {
		return Session{}, apperrors.Forbidden("This service may not open chat for this kind of account.", nil)
	}
	if !commcontract.ValidRef(r.ActorID) || (r.OperatorRef != "" && !commcontract.ValidRef(r.OperatorRef)) {
		return Session{}, apperrors.BadRequest("The account id is not valid.", nil)
	}
	name, err := commcontract.CleanDisplayName(r.DisplayName)
	if err != nil {
		return Session{}, apperrors.BadRequest("The display name is not valid: "+err.Error()+".", nil)
	}
	photo, err := commcontract.CleanPhotoURL(r.PhotoURL)
	if err != nil {
		return Session{}, apperrors.BadRequest("The photo is not valid: "+err.Error()+".", nil)
	}
	if err := s.store.EnsureIdentity(ctx, s.db, r.ActorType, r.ActorID, name); err != nil {
		return Session{}, err
	}
	// Like the name, the photo belongs to the account's own service.
	if err := s.store.SetIdentityPhoto(ctx, s.db, r.ActorType, r.ActorID, photo); err != nil {
		return Session{}, err
	}
	// The calling service owns this account's name, so CF Meet is brought up
	// to date on every session (CF Meet only writes when it changed).
	u, err := s.cf.EnsureUser(ctx, commcontract.ExternalID(r.ActorType, r.ActorID), name)
	if err != nil {
		return Session{}, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
	}
	if err := s.store.SetCFMeetUser(ctx, s.db, r.ActorType, r.ActorID, u.ID); err != nil {
		return Session{}, err
	}
	userID := u.ID
	token, err := s.cf.IssueChatToken(ctx, userID, s.ttl)
	if err != nil {
		return Session{}, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
	}
	if err := s.store.Log(ctx, s.db, threadrepositories.Access{Caller: caller, Action: "SESSION_ISSUED", ActorType: r.ActorType, ActorID: r.ActorID, OperatorRef: r.OperatorRef}); err != nil {
		// An unaudited session must not be handed out.
		return Session{}, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
	}
	return Session{UserToken: token.Token, ExpiresAt: token.ExpiresAt, UserID: userID}, nil
}

// ensureUser returns the account's CF Meet user id, creating the user once.
func (s *Service) ensureUser(ctx context.Context, actorType, actorID string) (string, error) {
	id, err := s.store.Identity(ctx, s.db, actorType, actorID)
	if err != nil {
		return "", err
	}
	if id.CFMeetUserID != "" {
		return id.CFMeetUserID, nil
	}
	u, err := s.cf.EnsureUser(ctx, commcontract.ExternalID(actorType, actorID), id.DisplayName)
	if err != nil {
		return "", err
	}
	if err := s.store.SetCFMeetUser(ctx, s.db, actorType, actorID, u.ID); err != nil {
		return "", err
	}
	return u.ID, nil
}

// ---- thread list ----

// ThreadView is one thread as its participant sees it.
type ThreadView struct {
	ID             string     `json:"threadId"`
	Kind           string     `json:"kind"`
	SourceRef      string     `json:"sourceRef"`
	Title          string     `json:"title"`
	State          string     `json:"state"`
	CloseReason    string     `json:"closeReason,omitempty"`
	ClosedAt       *time.Time `json:"closedAt,omitempty"`
	ConversationID string     `json:"conversationId"`
	// CanMessage and CanCall are false once the thread is closed.
	CanMessage bool         `json:"canMessage"`
	CanCall    bool         `json:"canCall"`
	Other      *Participant `json:"counterpart,omitempty"`
	// CounterpartUserID is the other side's CF Meet user, so the app counts
	// only their typing and read receipts.
	CounterpartUserID string `json:"counterpartUserId,omitempty"`
	// Support lists the Karryam Support agents who joined, so the app labels
	// their messages.
	Support []SupportUser `json:"support,omitempty"`
}

// SupportUser is a support agent as a participant's app sees them.
type SupportUser struct {
	UserID      string `json:"userId"`
	DisplayName string `json:"displayName"`
}

// Participant is the other side of a thread: a name and a role, never contact
// details.
type Participant struct {
	Slot        string `json:"slot"`
	DisplayName string `json:"displayName"`
	// PhotoURL is the photo or logo the other side's service gave, if any.
	PhotoURL string `json:"photoUrl,omitempty"`
}

// ListThreads returns the threads an account can see.
func (s *Service) ListThreads(ctx context.Context, caller, actorType, actorID string) ([]ThreadView, error) {
	if !s.mayActFor(caller, actorType) {
		return nil, apperrors.Forbidden("This service may not read chats for this kind of account.", nil)
	}
	if !commcontract.ValidRef(actorID) {
		return nil, apperrors.BadRequest("The account id is not valid.", nil)
	}
	threads, err := s.store.ThreadsFor(ctx, s.db, actorType, actorID, s.now(), 100)
	if err != nil {
		return nil, err
	}
	out := make([]ThreadView, 0, len(threads))
	for _, t := range threads {
		members, err := s.store.Members(ctx, s.db, t.ID)
		if err != nil {
			return nil, err
		}
		view := ThreadView{ID: t.ID, Kind: t.Kind, SourceRef: t.SourceRef, Title: t.Title, State: t.State, CloseReason: t.CloseReason,
			ClosedAt: t.ClosedAt, ConversationID: t.ConversationID, CanMessage: t.State == threadmodels.StateOpen, CanCall: t.State == threadmodels.StateOpen}
		if other, ok := threadmodels.Counterpart(members, actorType, actorID); ok {
			// The account's own service names it; the thread only has the
			// name the producer knew.
			name, photo := other.DisplayName, ""
			if id, err := s.store.Identity(ctx, s.db, other.ActorType, other.ActorID); err == nil {
				name, photo = id.DisplayName, id.PhotoURL
				view.CounterpartUserID = id.CFMeetUserID
			}
			view.Other = &Participant{Slot: other.Slot, DisplayName: name, PhotoURL: photo}
		}
		if s.support != nil {
			agents, err := s.support.SupportUsers(ctx, s.db, t.ID)
			if err != nil {
				return nil, err
			}
			for _, a := range agents {
				view.Support = append(view.Support, SupportUser{UserID: a.UserID, DisplayName: a.DisplayName})
			}
		}
		out = append(out, view)
	}
	return out, nil
}

// ---- calls ----

// CallRequest asks to ring the other participant of a thread.
type CallRequest struct {
	ThreadID    string
	ActorType   string
	ActorID     string
	OperatorRef string
	// EndpointID is the caller device's CF Meet calling endpoint (from its
	// calling session). CF Meet checks it belongs to the caller.
	EndpointID string
	// RequestKey makes a retried tap one call, not two.
	RequestKey string
}

// CallResult names the CF Meet call the app then joins. SessionID is the
// caller's own call session: the device uses it to fetch its media
// credential from CF Meet.
type CallResult struct {
	CallID    string `json:"callId"`
	State     string `json:"state"`
	SessionID string `json:"sessionId"`
}

// PlaceCall rings the other participant of an open thread. Both sides must be
// its active members right now; anything else answers not found, so a caller
// cannot learn whether a thread they are not in exists.
func (s *Service) PlaceCall(ctx context.Context, caller string, r CallRequest) (CallResult, error) {
	if !s.mayActFor(caller, r.ActorType) {
		return CallResult{}, apperrors.Forbidden("This service may not place calls for this kind of account.", nil)
	}
	if !commcontract.ValidRef(r.ActorID) || !validUUID(r.ThreadID) || !validUUID(r.EndpointID) || !commcontract.ValidRef(r.RequestKey) ||
		(r.OperatorRef != "" && !commcontract.ValidRef(r.OperatorRef)) {
		return CallResult{}, apperrors.BadRequest("The call request is not valid.", nil)
	}
	notFound := apperrors.NotFound("This chat is not available.", nil)
	// Who is calling whom, checked on the thread as it is now.
	parties := func(q database.Querier) (threadmodels.Thread, threadmodels.Member, threadmodels.Member, error) {
		t, members, err := s.store.LockOpenThread(ctx, q, r.ThreadID)
		if errors.Is(err, threadrepositories.ErrNotFound) {
			return t, threadmodels.Member{}, threadmodels.Member{}, notFound
		}
		if err != nil {
			return t, threadmodels.Member{}, threadmodels.Member{}, err
		}
		me, ok := threadmodels.IsActiveMember(members, r.ActorType, r.ActorID)
		if !ok {
			return t, me, me, notFound
		}
		if t.State != threadmodels.StateOpen {
			return t, me, me, apperrors.Conflict("This chat has ended. Contact support if you need help.", nil)
		}
		if t.ConversationID == "" {
			return t, me, me, apperrors.Unavailable("This chat is still being set up. Please try again in a moment.", nil)
		}
		other, ok := threadmodels.Counterpart(members, r.ActorType, r.ActorID)
		if !ok {
			return t, me, me, apperrors.Conflict("There is no one to call on this chat yet.", nil)
		}
		return t, me, other, nil
	}

	t, me, other, err := parties(s.db)
	if err != nil {
		return CallResult{}, err
	}
	myID, err := s.store.Identity(ctx, s.db, me.ActorType, me.ActorID)
	if err != nil {
		return CallResult{}, err
	}
	theirID, err := s.store.Identity(ctx, s.db, other.ActorType, other.ActorID)
	if err != nil {
		return CallResult{}, err
	}
	if myID.CFMeetUserID == "" || theirID.CFMeetUserID == "" {
		return CallResult{}, apperrors.Unavailable("This chat is still being set up. Please try again in a moment.", nil)
	}
	// CF Meet is called outside any transaction: a slow call never holds the
	// thread, and the request key makes a retried tap the same call.
	call, err := s.cf.PlaceVoiceCall(ctx, r.ThreadID+":"+r.ActorType+":"+r.ActorID+":"+r.RequestKey, myID.CFMeetUserID, r.EndpointID, theirID.CFMeetUserID, me.DisplayName)
	if err != nil {
		return CallResult{}, apperrors.Unavailable("The call could not be placed. Please try again.", err)
	}
	// Record it against the thread as it is now. If the thread closed or a
	// side was replaced meanwhile, or the record cannot be written, the call
	// is stopped: a call this service does not know about could never be
	// ended when the thread closes.
	err = s.tx(ctx, func(q database.Querier) error {
		now, meNow, otherNow, err := parties(q)
		if err != nil {
			return err
		}
		if now.ID != t.ID || meNow.Key() != me.Key() || otherNow.Key() != other.Key() {
			return apperrors.Conflict("This chat changed while calling. Please try again.", nil)
		}
		if err := s.store.InsertCall(ctx, q, call.ID, t.ID, me, other); err != nil {
			return err
		}
		return s.store.Log(ctx, q, threadrepositories.Access{Caller: caller, Action: "CALL_PLACED", ActorType: r.ActorType, ActorID: r.ActorID,
			OperatorRef: r.OperatorRef, ThreadID: t.ID, Detail: map[string]any{"callId": call.ID}})
	})
	if err != nil {
		if stopErr := s.cf.StopCall(ctx, call); stopErr != nil && !cfmeet.IsNotFound(stopErr) {
			// Both failed: report the call so an operator can end it.
			return CallResult{}, apperrors.Unavailable("The call could not be placed. Please try again.", fmt.Errorf("record call %s: %v; stop: %v", call.ID, err, stopErr))
		}
		return CallResult{}, err
	}
	return CallResult{CallID: call.ID, State: call.State, SessionID: call.InitiatorSessionID}, nil
}

// RevokeAccess cuts an account off chat and calls at once: its service calls
// it when the account is suspended, deactivated or deleted. CF Meet ends
// every session the account holds and its live calls are hung up. The
// account's service refuses new chat sessions from then on (its Admit
// check), so nothing comes back until the account is active again.
func (s *Service) RevokeAccess(ctx context.Context, caller, actorType, actorID, reason string) error {
	if !s.mayActFor(caller, actorType) {
		return apperrors.Forbidden("This service may not act for this kind of account.", nil)
	}
	if !commcontract.ValidRef(actorID) || (reason != "" && !commcontract.ValidRef(reason)) {
		return apperrors.BadRequest("The request is not valid.", nil)
	}
	id, err := s.store.Identity(ctx, s.db, actorType, actorID)
	if errors.Is(err, threadrepositories.ErrNotFound) {
		// Never opened chat: there is nothing to cut off.
		return nil
	}
	if err != nil {
		return err
	}
	if id.CFMeetUserID != "" {
		if err := s.cf.RevokeSessions(ctx, id.CFMeetUserID); err != nil && !cfmeet.IsNotFound(err) {
			return apperrors.Unavailable("Chat access could not be revoked. Please try again.", err)
		}
	}
	calls, err := s.store.ActiveCallsFor(ctx, s.db, actorType, actorID)
	if err != nil {
		return err
	}
	for _, c := range calls {
		call, err := s.cf.GetCall(ctx, c.ID)
		if err == nil && !call.Terminal() {
			err = s.cf.StopCall(ctx, call)
		}
		if err != nil && !cfmeet.IsNotFound(err) {
			return apperrors.Unavailable("Chat access could not be revoked. Please try again.", err)
		}
		if err := s.store.MarkCallEnded(ctx, s.db, c.ID); err != nil {
			return err
		}
	}
	return s.store.Log(ctx, s.db, threadrepositories.Access{Caller: caller, Action: "ACCESS_REVOKED", ActorType: actorType, ActorID: actorID,
		Detail: map[string]any{"reason": reason}})
}

// EndCallRequest asks to hang up or cancel a call placed through a thread.
// The call id is enough: a callee's device learns of a call from CF Meet
// without its thread.
type EndCallRequest struct {
	CallID      string
	ActorType   string
	ActorID     string
	OperatorRef string
}

// EndCall hangs up (or cancels, while ringing) a call of the thread that the
// account is on. CF Meet devices cannot end a call themselves; this is their
// hang-up button. Anything but the account's own live call answers not found.
func (s *Service) EndCall(ctx context.Context, caller string, r EndCallRequest) error {
	if !s.mayActFor(caller, r.ActorType) {
		return apperrors.Forbidden("This service may not end calls for this kind of account.", nil)
	}
	if !commcontract.ValidRef(r.ActorID) || !validUUID(r.CallID) || (r.OperatorRef != "" && !commcontract.ValidRef(r.OperatorRef)) {
		return apperrors.BadRequest("The request is not valid.", nil)
	}
	record, threadID, err := s.store.ActiveCall(ctx, s.db, r.CallID)
	if errors.Is(err, threadrepositories.ErrNotFound) || (err == nil && !record.Involves(r.ActorType, r.ActorID)) {
		return apperrors.NotFound("This call is not available.", nil)
	}
	if err != nil {
		return err
	}
	call, err := s.cf.GetCall(ctx, r.CallID)
	if cfmeet.IsNotFound(err) {
		return s.store.MarkCallEnded(ctx, s.db, r.CallID)
	}
	if err != nil {
		return apperrors.Unavailable("The call could not be ended. Please try again.", err)
	}
	if err := s.cf.StopCall(ctx, call); err != nil {
		if !cfmeet.Retryable(err) {
			return apperrors.Unavailable("The call could not be ended. Please try again.", err)
		}
		// A stale version usually means the call just moved on; re-read once.
		fresh, getErr := s.cf.GetCall(ctx, r.CallID)
		if getErr != nil || s.cf.StopCall(ctx, fresh) != nil {
			return apperrors.Unavailable("The call could not be ended. Please try again.", err)
		}
	}
	if err := s.store.MarkCallEnded(ctx, s.db, r.CallID); err != nil {
		return err
	}
	return s.store.Log(ctx, s.db, threadrepositories.Access{Caller: caller, Action: "CALL_ENDED", ActorType: r.ActorType, ActorID: r.ActorID,
		OperatorRef: r.OperatorRef, ThreadID: threadID, Detail: map[string]any{"callId": r.CallID}})
}

func validUUID(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i, r := range s {
		switch i {
		case 8, 13, 18, 23:
			if r != '-' {
				return false
			}
		default:
			if !(r >= '0' && r <= '9' || r >= 'a' && r <= 'f' || r >= 'A' && r <= 'F') {
				return false
			}
		}
	}
	return true
}

// errorCode extracts a short, secret-free code from a sync failure.
func errorCode(err error) string {
	var api *cfmeet.APIError
	if errors.As(err, &api) {
		return fmt.Sprintf("CFMEET_%d_%s", api.Status, api.Code)
	}
	return "SYNC_ERROR"
}
