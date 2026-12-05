package threadusecases

// Karryam Support in chats.
//
// Support finds the chats of an order, delivery, booking or trip, reads their
// full history, opens their photos and voice notes, and may join an open chat
// to talk with its participants. The calling service (the admin back office)
// authenticates the agent and checks they may handle support; this service
// only acts for agents, requires a support case for everything, and writes
// every lookup, read, file, join and leave to the access log before answering.
//
// Reading goes through the Karryam system user that owns every chat: CF Meet
// shows a member only what was sent after they joined, so an agent's own
// membership could never show the history. The system user's tokens never
// leave this process; only the messages do.
//
// A join is temporary. It lapses on its own (SupportExpiryPass), and support
// shows to the participants as "Karryam Support · <first name>".

import (
	"context"
	"errors"
	"strings"
	"sync"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/database"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

// SupportStore is the persistence of support joins.
type SupportStore interface {
	JoinSupport(ctx context.Context, q database.Querier, threadID string, m threadrepositories.SupportMember) error
	LeaveSupport(ctx context.Context, q database.Querier, threadID, agentID string, now time.Time) (bool, error)
	ActiveSupport(ctx context.Context, q database.Querier, threadID string, now time.Time) ([]threadrepositories.SupportMember, error)
	ExpireSupport(ctx context.Context, q database.Querier, now time.Time, limit int) (int64, error)
	ThreadsByReference(ctx context.Context, q database.Querier, sourceRef string, limit int) ([]threadmodels.Thread, error)
	SupportUsers(ctx context.Context, q database.Querier, threadID string) ([]threadrepositories.SupportUser, error)
	SetLegalHold(ctx context.Context, q database.Querier, threadID string, hold bool) (bool, error)
}

// Reader reads a conversation's history with a device of the system user.
type Reader interface {
	OpenChatDevice(ctx context.Context, userToken, installationID string) (cfmeet.Device, error)
	Messages(ctx context.Context, clientToken, conversationID string, beforeSequence int64, limit int) ([]cfmeet.Message, error)
	AttachmentDownload(ctx context.Context, clientToken, conversationID, attachmentID string) (cfmeet.AttachmentLink, error)
}

const (
	// DefaultSupportJoin is how long a join lasts unless asked otherwise.
	DefaultSupportJoin = time.Hour
	// MaxSupportJoin caps a join; support joins again if they need longer.
	MaxSupportJoin = 4 * time.Hour
	// supportReaderInstallation names the system user's one reading device.
	supportReaderInstallation = "karryam-support-reader"
)

// SupportAgent is the person acting, as the calling service authenticated
// them, and the case they act for.
type SupportAgent struct {
	ID        string
	FirstName string
	CaseRef   string
}

func (s *Service) admitSupport(caller string, a SupportAgent) error {
	if s.support == nil || s.reader == nil {
		return apperrors.Unavailable("Support access to chats is not available yet.", nil)
	}
	if !s.maySupport(caller) {
		return apperrors.Forbidden("This service may not act for support.", nil)
	}
	if !commcontract.ValidRef(a.ID) {
		return apperrors.BadRequest("The support agent id is not valid.", nil)
	}
	if !commcontract.ValidRef(a.CaseRef) {
		return apperrors.BadRequest("A support case reference is required.", nil)
	}
	return nil
}

func (s *Service) supportLog(ctx context.Context, q database.Querier, caller string, a SupportAgent, action, threadID string, detail map[string]any) error {
	if detail == nil {
		detail = map[string]any{}
	}
	detail["case"] = a.CaseRef
	if err := s.store.Log(ctx, q, threadrepositories.Access{Caller: caller, Action: action, ActorType: commcontract.ActorSupport, ActorID: a.ID,
		ThreadID: threadID, Detail: detail}); err != nil {
		// Unaudited support access must not happen.
		return apperrors.Unavailable("Support access is unavailable right now. Please try again.", err)
	}
	return nil
}

// SupportName is how support shows in a chat.
func SupportName(firstName string) string {
	if parts := strings.Fields(firstName); len(parts) > 0 {
		if name, err := commcontract.CleanDisplayName("Karryam Support · " + parts[0]); err == nil {
			return name
		}
	}
	return "Karryam Support"
}

// ---- find ----

// SupportThread is one chat as support sees it.
type SupportThread struct {
	ID           string               `json:"threadId"`
	Kind         string               `json:"kind"`
	SourceRef    string               `json:"sourceRef"`
	Title        string               `json:"title"`
	State        string               `json:"state"`
	CloseReason  string               `json:"closeReason,omitempty"`
	ClosedAt     *time.Time           `json:"closedAt,omitempty"`
	LegalHold    bool                 `json:"legalHold"`
	Participants []SupportParticipant `json:"participants"`
	Support      []SupportPresence    `json:"support"`
	// Readable: the history still exists in CF Meet.
	Readable bool `json:"readable"`
	// Joinable: the chat is open, so support can talk in it.
	Joinable bool `json:"joinable"`
}

// SupportParticipant is a participant: a role and a name, never contact
// details or account ids.
type SupportParticipant struct {
	Slot        string `json:"slot"`
	DisplayName string `json:"displayName"`
	Current     bool   `json:"current"`
}

// SupportPresence is an agent currently in the chat.
type SupportPresence struct {
	DisplayName string    `json:"displayName"`
	CaseRef     string    `json:"caseRef"`
	Until       time.Time `json:"until"`
}

// SupportThreads lists the chats about one order, delivery, booking or trip.
func (s *Service) SupportThreads(ctx context.Context, caller string, a SupportAgent, reference string) ([]SupportThread, error) {
	if err := s.admitSupport(caller, a); err != nil {
		return nil, err
	}
	reference = strings.TrimSpace(reference)
	if !commcontract.ValidRef(reference) {
		return nil, apperrors.BadRequest("An order, delivery, booking or trip reference is required.", nil)
	}
	threads, err := s.support.ThreadsByReference(ctx, s.db, reference, 50)
	if err != nil {
		return nil, err
	}
	out := make([]SupportThread, 0, len(threads))
	for _, t := range threads {
		view, err := s.supportView(ctx, t)
		if err != nil {
			return nil, err
		}
		out = append(out, view)
	}
	if err := s.supportLog(ctx, s.db, caller, a, "SUPPORT_LOOKUP", "", map[string]any{"reference": reference, "found": len(out)}); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *Service) supportView(ctx context.Context, t threadmodels.Thread) (SupportThread, error) {
	members, err := s.store.Members(ctx, s.db, t.ID)
	if err != nil {
		return SupportThread{}, err
	}
	view := SupportThread{ID: t.ID, Kind: t.Kind, SourceRef: t.SourceRef, Title: t.Title, State: t.State, CloseReason: t.CloseReason,
		ClosedAt: t.ClosedAt, LegalHold: t.LegalHold, Participants: []SupportParticipant{}, Support: []SupportPresence{},
		Readable: t.ConversationID != "" && t.State != threadmodels.StatePurged, Joinable: t.ConversationID != "" && t.State == threadmodels.StateOpen}
	for _, m := range members {
		name := m.DisplayName
		if id, err := s.store.Identity(ctx, s.db, m.ActorType, m.ActorID); err == nil {
			name = id.DisplayName
		}
		view.Participants = append(view.Participants, SupportParticipant{Slot: m.Slot, DisplayName: name, Current: m.State == threadmodels.MemberActive})
	}
	agents, err := s.support.ActiveSupport(ctx, s.db, t.ID, s.now())
	if err != nil {
		return SupportThread{}, err
	}
	for _, m := range agents {
		view.Support = append(view.Support, SupportPresence{DisplayName: m.DisplayName, CaseRef: m.CaseRef, Until: m.ExpiresAt})
	}
	return view, nil
}

// ---- read ----

// SupportMessage is one message of a transcript.
type SupportMessage struct {
	ID          string   `json:"messageId"`
	Sequence    int64    `json:"sequence"`
	SenderRole  string   `json:"senderRole"`
	SenderName  string   `json:"senderName"`
	Text        string   `json:"text"`
	CreatedAt   string   `json:"createdAt"`
	ReplyToID   string   `json:"replyToMessageId,omitempty"`
	Attachments []string `json:"attachmentIds"`
	// Notice: a system line (a missed call, the chat closing).
	Notice  bool `json:"notice"`
	Deleted bool `json:"deleted"`
}

// Transcript is one page of a chat's history, newest first.
type Transcript struct {
	Thread   SupportThread    `json:"thread"`
	Messages []SupportMessage `json:"messages"`
	// Before is the sequence to ask for the next, older page; 0 at the start.
	Before int64 `json:"before"`
}

// readableThread loads a thread support may read.
func (s *Service) readableThread(ctx context.Context, threadID string) (threadmodels.Thread, error) {
	notFound := apperrors.NotFound("This chat does not exist or has been deleted.", nil)
	if !validUUID(threadID) {
		return threadmodels.Thread{}, notFound
	}
	t, err := s.store.Thread(ctx, s.db, threadID)
	if errors.Is(err, threadrepositories.ErrNotFound) {
		return threadmodels.Thread{}, notFound
	}
	if err != nil {
		return threadmodels.Thread{}, err
	}
	if t.ConversationID == "" || t.State == threadmodels.StatePurged {
		return threadmodels.Thread{}, notFound
	}
	return t, nil
}

// SupportTranscript reads a page of a chat's history.
func (s *Service) SupportTranscript(ctx context.Context, caller string, a SupportAgent, threadID string, before int64, limit int) (Transcript, error) {
	if err := s.admitSupport(caller, a); err != nil {
		return Transcript{}, err
	}
	if limit < 1 || limit > 100 {
		limit = 50
	}
	t, err := s.readableThread(ctx, threadID)
	if err != nil {
		return Transcript{}, err
	}
	view, err := s.supportView(ctx, t)
	if err != nil {
		return Transcript{}, err
	}
	// Audit before reading: a read that fails half way still counts.
	if err := s.supportLog(ctx, s.db, caller, a, "SUPPORT_READ", t.ID, map[string]any{"before": before, "limit": limit}); err != nil {
		return Transcript{}, err
	}
	token, err := s.readerToken(ctx)
	if err != nil {
		return Transcript{}, apperrors.Unavailable("Chat history is unavailable right now. Please try again.", err)
	}
	raw, err := s.reader.Messages(ctx, token, t.ConversationID, before, limit)
	if err != nil {
		s.dropReaderToken(err)
		return Transcript{}, apperrors.Unavailable("Chat history is unavailable right now. Please try again.", err)
	}
	senders, err := s.senderNames(ctx, t)
	if err != nil {
		return Transcript{}, err
	}
	out := Transcript{Thread: view, Messages: make([]SupportMessage, 0, len(raw))}
	for _, m := range raw {
		who, ok := senders[m.SenderID]
		if !ok {
			who = sender{role: "former", name: "Former participant"}
		}
		msg := SupportMessage{ID: m.ID, Sequence: m.Sequence, SenderRole: who.role, SenderName: who.name, CreatedAt: m.CreatedAt,
			ReplyToID: m.ReplyToID, Attachments: m.AttachmentIDs, Notice: m.Managed.Presentation == "ANNOUNCEMENT",
			Deleted: m.Lifecycle != "" && m.Lifecycle != "ACTIVE"}
		if msg.Attachments == nil {
			msg.Attachments = []string{}
		}
		if !msg.Deleted {
			msg.Text = m.Managed.Text
		}
		out.Messages = append(out.Messages, msg)
	}
	if len(raw) == limit {
		out.Before = raw[len(raw)-1].Sequence
	}
	return out, nil
}

type sender struct{ role, name string }

// senderNames maps the CF Meet users of a chat to who they are: every member
// it ever had, the agents who joined, and Karryam itself.
func (s *Service) senderNames(ctx context.Context, t threadmodels.Thread) (map[string]sender, error) {
	out := map[string]sender{}
	members, err := s.store.Members(ctx, s.db, t.ID)
	if err != nil {
		return nil, err
	}
	for _, m := range members {
		id, err := s.store.Identity(ctx, s.db, m.ActorType, m.ActorID)
		if err != nil || id.CFMeetUserID == "" {
			continue
		}
		out[id.CFMeetUserID] = sender{role: m.Slot, name: id.DisplayName}
	}
	if id, err := s.store.Identity(ctx, s.db, systemActorType, systemActorID); err == nil && id.CFMeetUserID != "" {
		out[id.CFMeetUserID] = sender{role: "karryam", name: systemDisplayName}
	}
	return out, nil
}

// SupportAttachment grants a short-lived link to one photo or voice note.
func (s *Service) SupportAttachment(ctx context.Context, caller string, a SupportAgent, threadID, attachmentID string) (cfmeet.AttachmentLink, error) {
	if err := s.admitSupport(caller, a); err != nil {
		return cfmeet.AttachmentLink{}, err
	}
	if !validUUID(attachmentID) {
		return cfmeet.AttachmentLink{}, apperrors.NotFound("This file does not exist.", nil)
	}
	t, err := s.readableThread(ctx, threadID)
	if err != nil {
		return cfmeet.AttachmentLink{}, err
	}
	if err := s.supportLog(ctx, s.db, caller, a, "SUPPORT_FILE", t.ID, map[string]any{"attachment": attachmentID}); err != nil {
		return cfmeet.AttachmentLink{}, err
	}
	token, err := s.readerToken(ctx)
	if err != nil {
		return cfmeet.AttachmentLink{}, apperrors.Unavailable("This file is unavailable right now. Please try again.", err)
	}
	// CF Meet only grants files of this conversation to its members.
	link, err := s.reader.AttachmentDownload(ctx, token, t.ConversationID, attachmentID)
	if cfmeet.IsNotFound(err) {
		return cfmeet.AttachmentLink{}, apperrors.NotFound("This file does not exist.", nil)
	}
	if err != nil {
		s.dropReaderToken(err)
		return cfmeet.AttachmentLink{}, apperrors.Unavailable("This file is unavailable right now. Please try again.", err)
	}
	return link, nil
}

// readerCache is the system user's reading device.
type readerCache struct {
	mu        sync.Mutex
	token     string
	expiresAt time.Time
}

// readerToken returns a client token of the system user's reading device,
// opening one when there is none or it is about to expire.
func (s *Service) readerToken(ctx context.Context) (string, error) {
	c := &s.readerCache
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.token != "" && s.now().Add(time.Minute).Before(c.expiresAt) {
		return c.token, nil
	}
	system, err := s.systemUser(ctx)
	if err != nil {
		return "", err
	}
	user, err := s.cf.IssueChatToken(ctx, system, 15*time.Minute)
	if err != nil {
		return "", err
	}
	device, err := s.reader.OpenChatDevice(ctx, user.Token, supportReaderInstallation)
	if err != nil {
		return "", err
	}
	c.token, c.expiresAt = device.ClientToken, device.ExpiresAt
	return c.token, nil
}

// dropReaderToken forgets a token CF Meet no longer accepts.
func (s *Service) dropReaderToken(err error) {
	var api *cfmeet.APIError
	if errors.As(err, &api) && api.Status == 401 {
		s.readerCache.mu.Lock()
		s.readerCache.token = ""
		s.readerCache.mu.Unlock()
	}
}

// ---- join ----

// SupportJoinResult is what support needs to talk in the chat.
type SupportJoinResult struct {
	Session
	ConversationID string    `json:"conversationId"`
	DisplayName    string    `json:"displayName"`
	Until          time.Time `json:"until"`
}

// SupportJoin puts an agent into an open chat for a while and returns their
// chat session. The participants see "Karryam Support · <first name>" join.
// Joining again renews the time.
func (s *Service) SupportJoin(ctx context.Context, caller string, a SupportAgent, threadID string, duration time.Duration) (SupportJoinResult, error) {
	if err := s.admitSupport(caller, a); err != nil {
		return SupportJoinResult{}, err
	}
	if duration <= 0 {
		duration = DefaultSupportJoin
	}
	if duration < 5*time.Minute || duration > MaxSupportJoin {
		return SupportJoinResult{}, apperrors.BadRequest("A join lasts between 5 minutes and 4 hours.", nil)
	}
	if !validUUID(threadID) {
		return SupportJoinResult{}, apperrors.NotFound("This chat is not open.", nil)
	}
	name := SupportName(a.FirstName)
	now := s.now()
	until := now.Add(duration)
	var conversationID string
	err := s.tx(ctx, func(q database.Querier) error {
		t, _, err := s.store.LockOpenThread(ctx, q, threadID)
		if errors.Is(err, threadrepositories.ErrNotFound) || (err == nil && (t.State != threadmodels.StateOpen || t.ConversationID == "")) {
			return apperrors.NotFound("This chat is not open. Closed chats can still be read.", nil)
		}
		if err != nil {
			return err
		}
		conversationID = t.ConversationID
		if err := s.store.EnsureIdentity(ctx, q, commcontract.ActorSupport, a.ID, name); err != nil {
			return err
		}
		if err := s.support.JoinSupport(ctx, q, t.ID, threadrepositories.SupportMember{AgentID: a.ID, DisplayName: name, CaseRef: a.CaseRef,
			JoinedAt: now, ExpiresAt: until}); err != nil {
			return err
		}
		return s.supportLog(ctx, q, caller, a, "SUPPORT_JOINED", t.ID, map[string]any{"until": until})
	})
	if err != nil {
		return SupportJoinResult{}, err
	}
	// The agent's name is support's to set: bring CF Meet up to date.
	u, err := s.cf.EnsureUser(ctx, commcontract.ExternalID(commcontract.ActorSupport, a.ID), name)
	if err != nil {
		return SupportJoinResult{}, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
	}
	if err := s.store.SetCFMeetUser(ctx, s.db, commcontract.ActorSupport, a.ID, u.ID); err != nil {
		return SupportJoinResult{}, err
	}
	ttl := min(s.ttl, duration)
	token, err := s.cf.IssueChatToken(ctx, u.ID, ttl)
	if err != nil {
		return SupportJoinResult{}, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
	}
	return SupportJoinResult{Session: Session{UserToken: token.Token, ExpiresAt: token.ExpiresAt, UserID: u.ID},
		ConversationID: conversationID, DisplayName: name, Until: until}, nil
}

// SupportLeave takes an agent out of a chat now.
func (s *Service) SupportLeave(ctx context.Context, caller string, a SupportAgent, threadID string) error {
	if err := s.admitSupport(caller, a); err != nil {
		return err
	}
	if !validUUID(threadID) {
		return apperrors.NotFound("You are not in this chat.", nil)
	}
	return s.tx(ctx, func(q database.Querier) error {
		left, err := s.support.LeaveSupport(ctx, q, threadID, a.ID, s.now())
		if err != nil {
			return err
		}
		if !left {
			return apperrors.NotFound("You are not in this chat.", nil)
		}
		return s.supportLog(ctx, q, caller, a, "SUPPORT_LEFT", threadID, nil)
	})
}

// SupportLegalHold puts a chat on legal hold, so it is never deleted until
// the hold is lifted, or lifts it (the chat is then deleted at the end of its
// keep period as usual). Audited like every support action.
func (s *Service) SupportLegalHold(ctx context.Context, caller string, a SupportAgent, threadID string, hold bool) error {
	if err := s.admitSupport(caller, a); err != nil {
		return err
	}
	if !validUUID(threadID) {
		return apperrors.NotFound("This chat is not available.", nil)
	}
	action := "LEGAL_HOLD_SET"
	if !hold {
		action = "LEGAL_HOLD_LIFTED"
	}
	return s.tx(ctx, func(q database.Querier) error {
		found, err := s.support.SetLegalHold(ctx, q, threadID, hold)
		if err != nil {
			return err
		}
		if !found {
			return apperrors.NotFound("This chat is not available. It may already have been deleted.", nil)
		}
		return s.supportLog(ctx, q, caller, a, action, threadID, nil)
	})
}

// SupportExpiryPass ends joins that ran out; the sync then removes the
// agents from CF Meet.
func (s *Service) SupportExpiryPass(ctx context.Context, limit int) (int64, error) {
	if s.support == nil {
		return 0, nil
	}
	return s.support.ExpireSupport(ctx, s.db, s.now(), limit)
}
