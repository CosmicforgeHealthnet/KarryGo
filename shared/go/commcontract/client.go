package commcontract

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// Client is how a Karryam service asks communication-service for chat on
// behalf of a person it has just authenticated. Every request is signed with
// the service's own secret; communication-service only acts for the account
// types that service signs in.
type Client struct {
	BaseURL     string
	ServiceName string
	Secret      []byte
	HTTPClient  *http.Client
}

// ErrNotConfigured means chat is not set up for this service.
var ErrNotConfigured = errors.New("commcontract: communication-service is not configured")

// Error is communication-service's refusal. Message is safe to show a person.
type Error struct {
	Status  int
	Code    string
	Message string
}

func (e *Error) Error() string { return fmt.Sprintf("communication-service: %d %s", e.Status, e.Code) }

// Configured reports whether the client can be used.
func (c Client) Configured() bool {
	return strings.TrimSpace(c.BaseURL) != "" && c.ServiceName != "" && len(c.Secret) > 0
}

func (c Client) do(ctx context.Context, method, path string, query url.Values, body any, out any) error {
	if !c.Configured() {
		return ErrNotConfigured
	}
	var raw []byte
	if body != nil {
		var err error
		if raw, err = json.Marshal(body); err != nil {
			return err
		}
	}
	target := strings.TrimRight(c.BaseURL, "/") + path
	if len(query) > 0 {
		target += "?" + query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, method, target, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Accept", "application/json")
	if err := serviceauth.SignRequest(req, c.ServiceName, c.Secret, raw, time.Now().UTC()); err != nil {
		return err
	}
	httpClient := c.HTTPClient
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 15 * time.Second}
	}
	resp, err := httpClient.Do(req)
	if err != nil {
		return &Error{Status: http.StatusServiceUnavailable, Code: "UNREACHABLE", Message: "Chat is unavailable right now. Please try again."}
	}
	defer resp.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return err
	}
	if resp.StatusCode >= 300 {
		var envelope struct {
			Error struct {
				Code    string `json:"code"`
				Message string `json:"message"`
			} `json:"error"`
		}
		_ = json.Unmarshal(payload, &envelope)
		msg := envelope.Error.Message
		if msg == "" || resp.StatusCode >= 500 {
			msg = "Chat is unavailable right now. Please try again."
		}
		return &Error{Status: resp.StatusCode, Code: envelope.Error.Code, Message: msg}
	}
	var envelope struct {
		Data json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal(payload, &envelope); err != nil {
		return fmt.Errorf("communication-service: decode: %w", err)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(envelope.Data, out)
}

// Session is a CF Meet chat session for one device.
type Session struct {
	UserToken string    `json:"userToken"`
	ExpiresAt time.Time `json:"expiresAt"`
	UserID    string    `json:"userId"`
}

// SessionRequest names the account and, for a shared account, the person.
type SessionRequest struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	DisplayName string `json:"displayName"`
	OperatorRef string `json:"operatorRef,omitempty"`
	// PhotoURL is the account's own photo or logo, shown to the other side
	// of its chats: an https URL or a gateway path ("/api/v1/..."). Empty
	// keeps initials.
	PhotoURL string `json:"photoUrl,omitempty"`
}

// IssueSession asks for a chat session. The caller must already have
// authenticated the person and checked they may act as the account.
func (c Client) IssueSession(ctx context.Context, r SessionRequest) (Session, error) {
	var out Session
	err := c.do(ctx, http.MethodPost, "/internal/communication/v1/sessions", nil, r, &out)
	return out, err
}

// Counterpart is the other side of a thread.
type Counterpart struct {
	Slot        string `json:"slot"`
	DisplayName string `json:"displayName"`
	PhotoURL    string `json:"photoUrl,omitempty"`
}

// Thread is one conversation as its participant sees it.
type Thread struct {
	ThreadID       string       `json:"threadId"`
	Kind           string       `json:"kind"`
	SourceRef      string       `json:"sourceRef"`
	Title          string       `json:"title"`
	State          string       `json:"state"`
	CloseReason    string       `json:"closeReason,omitempty"`
	ClosedAt       *time.Time   `json:"closedAt,omitempty"`
	ConversationID string       `json:"conversationId"`
	CanMessage     bool         `json:"canMessage"`
	CanCall        bool         `json:"canCall"`
	Counterpart    *Counterpart `json:"counterpart,omitempty"`
	// CounterpartUserID is the other side's CF Meet user.
	CounterpartUserID string `json:"counterpartUserId,omitempty"`
	// Support lists the Karryam Support agents who joined the chat.
	Support []SupportUser `json:"support,omitempty"`
}

// SupportUser is a support agent in a chat.
type SupportUser struct {
	UserID      string `json:"userId"`
	DisplayName string `json:"displayName"`
}

// AppFields is what every app's thread list adds about the other side and
// support: the counterpart's CF Meet user and the support agents.
func (t Thread) AppFields() map[string]any {
	support := make([]map[string]string, 0, len(t.Support))
	for _, s := range t.Support {
		support = append(support, map[string]string{"user_id": s.UserID, "display_name": s.DisplayName})
	}
	return map[string]any{"counterpart_user_id": t.CounterpartUserID, "support": support}
}

// Threads lists the account's visible threads.
func (c Client) Threads(ctx context.Context, actorType, actorID string) ([]Thread, error) {
	var out struct {
		Threads []Thread `json:"threads"`
	}
	err := c.do(ctx, http.MethodGet, "/internal/communication/v1/threads", url.Values{"actorType": {actorType}, "actorId": {actorID}}, nil, &out)
	return out.Threads, err
}

// CallRequest rings the other participant of a thread.
type CallRequest struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	OperatorRef string `json:"operatorRef,omitempty"`
	EndpointID  string `json:"endpointId"`
	RequestKey  string `json:"requestKey"`
}

// CallResult names the CF Meet call to join. SessionID is the caller's call
// session, which its device exchanges for a media credential.
type CallResult struct {
	CallID    string `json:"callId"`
	State     string `json:"state"`
	SessionID string `json:"sessionId"`
}

// EndCallRequest names who is hanging up.
type EndCallRequest struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	OperatorRef string `json:"operatorRef,omitempty"`
}

// EndCall hangs up (or cancels) a call the account is on.
func (c Client) EndCall(ctx context.Context, callID string, r EndCallRequest) error {
	return c.do(ctx, http.MethodPost, "/internal/communication/v1/calls/"+url.PathEscape(callID)+"/end", nil, r, nil)
}

// RevokeAccess cuts an account off chat and calls at once. Call it when the
// account is suspended, deactivated or deleted; reason is a short code such
// as SUSPENDED. An account that never opened chat is a no-op.
func (c Client) RevokeAccess(ctx context.Context, actorType, actorID, reason string) error {
	body := map[string]string{"actorType": actorType, "actorId": actorID, "reason": reason}
	return c.do(ctx, http.MethodPost, "/internal/communication/v1/accounts/revoke", nil, body, nil)
}

// CutOff revokes an account's chat access in the background, retrying a
// few times, so a suspension or deletion never waits on chat or fails
// because chat is down. The account's own sign-in check already refuses new
// chat sessions; this ends the ones it holds. Does nothing when chat is not
// configured. It may be called inside the transaction that suspends the
// account: the first attempt waits a few seconds, so the suspension has
// committed before an app that is cut off asks for a new session.
func (c Client) CutOff(actorType, actorID, reason string) {
	if strings.TrimSpace(c.BaseURL) == "" || len(c.Secret) == 0 || !ValidRef(actorID) {
		return
	}
	go func() {
		for attempt := 0; attempt < 5; attempt++ {
			time.Sleep(time.Duration(attempt+1) * 3 * time.Second)
			ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
			err := c.RevokeAccess(ctx, actorType, actorID, reason)
			cancel()
			var refusal *Error
			if err == nil || (errors.As(err, &refusal) && refusal.Status < 500) {
				return
			}
		}
	}()
}

// PlaceCall rings the other side of an open thread the account is in.
func (c Client) PlaceCall(ctx context.Context, threadID string, r CallRequest) (CallResult, error) {
	var out CallResult
	err := c.do(ctx, http.MethodPost, "/internal/communication/v1/threads/"+url.PathEscape(threadID)+"/calls", nil, r, &out)
	return out, err
}

// ---- support ----

// SupportAgent is the HQ support agent the caller authenticated, and the
// support case they act for. Every support call needs both.
type SupportAgent struct {
	ID        string `json:"agentId"`
	FirstName string `json:"agentName"`
	CaseRef   string `json:"caseRef"`
}

func (a SupportAgent) query() url.Values {
	return url.Values{"agentId": {a.ID}, "agentName": {a.FirstName}, "caseRef": {a.CaseRef}}
}

// SupportThreads lists the chats about one order, delivery, booking or trip,
// as raw JSON for the caller to pass on.
func (c Client) SupportThreads(ctx context.Context, a SupportAgent, reference string) (json.RawMessage, error) {
	q := a.query()
	q.Set("reference", reference)
	var out json.RawMessage
	err := c.do(ctx, http.MethodGet, "/internal/communication/v1/support/threads", q, nil, &out)
	return out, err
}

// SupportMessages reads a page of a chat's history, newest first.
func (c Client) SupportMessages(ctx context.Context, a SupportAgent, threadID string, before int64, limit int) (json.RawMessage, error) {
	q := a.query()
	q.Set("before", strconv.FormatInt(before, 10))
	q.Set("limit", strconv.Itoa(limit))
	var out json.RawMessage
	err := c.do(ctx, http.MethodGet, "/internal/communication/v1/support/threads/"+url.PathEscape(threadID)+"/messages", q, nil, &out)
	return out, err
}

// SupportAttachment grants a short-lived link to a photo or voice note.
func (c Client) SupportAttachment(ctx context.Context, a SupportAgent, threadID, attachmentID string) (json.RawMessage, error) {
	var out json.RawMessage
	err := c.do(ctx, http.MethodGet, "/internal/communication/v1/support/threads/"+url.PathEscape(threadID)+"/attachments/"+url.PathEscape(attachmentID), a.query(), nil, &out)
	return out, err
}

// SupportJoin puts the agent into an open chat for minutes (5 to 240; 0
// means 60) and returns their chat session.
func (c Client) SupportJoin(ctx context.Context, a SupportAgent, threadID string, minutes int) (json.RawMessage, error) {
	body := struct {
		SupportAgent
		Minutes int `json:"minutes,omitempty"`
	}{a, minutes}
	var out json.RawMessage
	err := c.do(ctx, http.MethodPost, "/internal/communication/v1/support/threads/"+url.PathEscape(threadID)+"/join", nil, body, &out)
	return out, err
}

// SupportLegalHold puts a chat on legal hold (never deleted while held) or
// lifts the hold.
func (c Client) SupportLegalHold(ctx context.Context, a SupportAgent, threadID string, hold bool) error {
	body := struct {
		SupportAgent
		Hold bool `json:"hold"`
	}{a, hold}
	return c.do(ctx, http.MethodPost, "/internal/communication/v1/support/threads/"+url.PathEscape(threadID)+"/legal-hold", nil, body, nil)
}

// SupportLeave takes the agent out of a chat.
func (c Client) SupportLeave(ctx context.Context, a SupportAgent, threadID string) error {
	return c.do(ctx, http.MethodPost, "/internal/communication/v1/support/threads/"+url.PathEscape(threadID)+"/leave", nil, a, nil)
}
