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
func (c Client) EndCall(ctx context.Context, threadID, callID string, r EndCallRequest) error {
	return c.do(ctx, http.MethodPost, "/internal/communication/v1/threads/"+url.PathEscape(threadID)+"/calls/"+url.PathEscape(callID)+"/end", nil, r, nil)
}

// PlaceCall rings the other side of an open thread the account is in.
func (c Client) PlaceCall(ctx context.Context, threadID string, r CallRequest) (CallResult, error) {
	var out CallResult
	err := c.do(ctx, http.MethodPost, "/internal/communication/v1/threads/"+url.PathEscape(threadID)+"/calls", nil, r, &out)
	return out, err
}
