// Package cfmeet is communication-service's client for the CF Meet partner
// API. It is the only code that holds the platform credential (cfmk_…): the
// key never leaves this process, is never logged, and never reaches an app.
//
// Every mutating call carries an Idempotency-Key derived from what it does,
// so a retry after a timeout replays CF Meet's first answer instead of acting
// twice.
package cfmeet

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Client calls one CF Meet environment with one platform credential.
type Client struct {
	baseURL string
	key     string
	http    *http.Client
}

// New returns a client. baseURL is the API gateway origin
// (https://api.cfmeet.com); key is the cfmk_ platform credential.
func New(baseURL, key string, timeout time.Duration) (*Client, error) {
	u, err := url.Parse(strings.TrimRight(baseURL, "/"))
	if err != nil || u.Scheme != "https" || u.Host == "" || u.Path != "" {
		return nil, errors.New("cfmeet: base URL must be an https origin")
	}
	if !strings.HasPrefix(key, "cfmk_") {
		return nil, errors.New("cfmeet: credential must be a cfmk_ platform credential")
	}
	if timeout <= 0 {
		timeout = 15 * time.Second
	}
	return &Client{baseURL: u.String(), key: key, http: &http.Client{Timeout: timeout}}, nil
}

// APIError is a CF Meet refusal. It carries only the status, CF Meet's error
// code and its request id: never the request or response body, which may hold
// tokens.
type APIError struct {
	Status    int
	Code      string
	RequestID string
}

func (e *APIError) Error() string {
	return fmt.Sprintf("cfmeet: %d %s (request %s)", e.Status, e.Code, e.RequestID)
}

// Retryable reports whether err is worth retrying later: network failures,
// rate limits, conflicts on stale versions and CF Meet server errors.
func Retryable(err error) bool {
	var api *APIError
	if !errors.As(err, &api) {
		return err != nil
	}
	return api.Status == http.StatusTooManyRequests || api.Status == http.StatusConflict || api.Status >= 500
}

// IsNotFound reports whether CF Meet answered 404.
func IsNotFound(err error) bool {
	var api *APIError
	return errors.As(err, &api) && api.Status == http.StatusNotFound
}

// IsCode reports whether CF Meet refused with the given error code.
func IsCode(err error, code string) bool {
	var api *APIError
	return errors.As(err, &api) && api.Code == code
}

type request struct {
	method      string
	path        string
	body        any
	idempotency string
	actingUser  string
	// auth replaces the platform credential, for the few calls CF Meet only
	// takes from a user or device (a user token, a client token).
	auth string
}

func (c *Client) do(ctx context.Context, r request, out any) error {
	var payload io.Reader
	if r.body != nil {
		raw, err := json.Marshal(r.body)
		if err != nil {
			return fmt.Errorf("cfmeet: encode request: %w", err)
		}
		payload = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, r.method, c.baseURL+r.path, payload)
	if err != nil {
		return fmt.Errorf("cfmeet: build request: %w", err)
	}
	if r.auth != "" {
		req.Header.Set("Authorization", r.auth)
	} else {
		req.Header.Set("Authorization", "Bearer "+c.key)
	}
	req.Header.Set("Accept", "application/json")
	if r.body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if r.idempotency != "" {
		req.Header.Set("Idempotency-Key", r.idempotency)
	}
	if r.actingUser != "" {
		req.Header.Set("CF-Acting-Principal", r.actingUser)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		// The URL holds no secret, but the transport error can echo it; keep
		// only the operation.
		return fmt.Errorf("cfmeet: %s %s: request failed", r.method, routeOf(r.path))
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return fmt.Errorf("cfmeet: read response: %w", err)
	}
	if resp.StatusCode >= 300 {
		apiErr := &APIError{Status: resp.StatusCode, RequestID: resp.Header.Get("X-Request-Id")}
		var envelope struct {
			Error struct {
				Code      string `json:"code"`
				RequestID string `json:"requestId"`
			} `json:"error"`
		}
		if json.Unmarshal(raw, &envelope) == nil {
			apiErr.Code = envelope.Error.Code
			if envelope.Error.RequestID != "" {
				apiErr.RequestID = envelope.Error.RequestID
			}
		}
		return apiErr
	}
	if out == nil || len(raw) == 0 {
		return nil
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return fmt.Errorf("cfmeet: decode %s response: %w", routeOf(r.path), err)
	}
	return nil
}

// routeOf strips ids from a path so errors name the operation, not the data.
func routeOf(path string) string {
	parts := strings.Split(strings.SplitN(path, "?", 2)[0], "/")
	for i, p := range parts {
		if len(p) >= 32 {
			parts[i] = "{id}"
		}
	}
	return strings.Join(parts, "/")
}

// Key derives a stable Idempotency-Key from what an operation does.
func Key(parts ...string) string {
	sum := sha256.Sum256([]byte(strings.Join(parts, "\x1f")))
	return "comm-" + hex.EncodeToString(sum[:16])
}

// ---- users ----

// User is a CF Meet partner user.
type User struct {
	ID          string `json:"id"`
	ExternalID  string `json:"externalId"`
	DisplayName string `json:"displayName"`
	Status      string `json:"status"`
}

// EnsureUser creates the user, or returns the existing one with this external
// id (CF Meet is idempotent on externalId), and keeps its display name
// current.
func (c *Client) EnsureUser(ctx context.Context, externalID, displayName string) (User, error) {
	var u User
	err := c.do(ctx, request{method: http.MethodPost, path: "/v1/users", body: map[string]string{"externalId": externalID, "displayName": displayName},
		idempotency: Key("user", externalID, displayName)}, &u)
	if err != nil {
		return User{}, err
	}
	if u.ID == "" {
		return User{}, errors.New("cfmeet: user response has no id")
	}
	if u.DisplayName != displayName {
		if err := c.do(ctx, request{method: http.MethodPatch, path: "/v1/users/" + url.PathEscape(u.ID), body: map[string]string{"displayName": displayName},
			idempotency: Key("user-name", u.ID, displayName)}, &u); err != nil {
			return User{}, err
		}
	}
	return u, nil
}

// UserToken is a short-lived CF Meet user token for one device.
type UserToken struct {
	Token     string    `json:"token"`
	ExpiresAt time.Time `json:"expiresAt"`
}

// IssueChatToken mints a token that lets the user read and send in the
// conversations they are a member of and receive calls. It grants nothing
// else: membership, not the token, decides which conversations it reaches.
func (c *Client) IssueChatToken(ctx context.Context, userID string, ttl time.Duration) (UserToken, error) {
	var out UserToken
	body := map[string]any{"grants": map[string]any{"msg": []string{"read", "send"}, "call": []string{"receive"}}, "ttlSeconds": int(ttl.Seconds())}
	// No idempotency key: every request must mint a fresh token, and CF Meet
	// never replays a one-time secret.
	err := c.do(ctx, request{method: http.MethodPost, path: "/v1/users/" + url.PathEscape(userID) + "/tokens", body: body}, &out)
	if err == nil && out.Token == "" {
		err = errors.New("cfmeet: token response has no token")
	}
	return out, err
}

// RevokeSessions ends every token and device session the user holds right
// now: their open chat and calling connections stop working at once. New
// tokens can still be minted afterwards.
func (c *Client) RevokeSessions(ctx context.Context, userID string) error {
	return c.do(ctx, request{method: http.MethodPost, path: "/v1/users/" + url.PathEscape(userID) + "/revoke-sessions", body: map[string]any{}}, nil)
}

// ---- conversations ----

// Member is one CF Meet conversation member. The conversation summary lists
// current members only, with principalId and role; State is empty there.
type Member struct {
	PrincipalID string `json:"principalId"`
	Role        string `json:"role"`
	State       string `json:"state,omitempty"`
}

// Conversation is the part of a CF Meet conversation this service uses.
type Conversation struct {
	ID               string   `json:"conversationId"`
	LifecycleState   string   `json:"lifecycleState"`
	Version          int64    `json:"version"`
	OwnerPrincipalID string   `json:"ownerPrincipalId"`
	Members          []Member `json:"members"`
	MembersTruncated bool     `json:"membersTruncated"`
}

// ContextNamespace is the CF Meet context namespace of every Karryam thread.
const ContextNamespace = "karryam-thread"

// CreateConversation opens a MANAGED transaction conversation owned by
// ownerUserID. CF Meet keeps one live conversation per context reference, so
// creating it again returns the same conversation.
func (c *Client) CreateConversation(ctx context.Context, ownerUserID, contextRef, title string, retention time.Duration) (Conversation, error) {
	body := map[string]any{
		"contextClass": "TRANSACTION", "securityProfile": "MANAGED", "managedDisclosureAcknowledged": true,
		"context":          map[string]string{"namespace": ContextNamespace, "reference": contextRef},
		"retentionSeconds": int(retention.Seconds()),
		"readReceipts":     true,
	}
	if title != "" {
		body["title"] = title
	}
	var out Conversation
	err := c.do(ctx, request{method: http.MethodPost, path: "/v1/conversations", body: body, actingUser: ownerUserID, idempotency: Key("conversation", contextRef)}, &out)
	if err == nil && out.ID == "" {
		err = errors.New("cfmeet: conversation response has no id")
	}
	return out, err
}

// GetConversation reads a conversation through the application's
// administration view.
func (c *Client) GetConversation(ctx context.Context, id string) (Conversation, error) {
	var out Conversation
	err := c.do(ctx, request{method: http.MethodGet, path: "/v1/conversations/" + url.PathEscape(id)}, &out)
	return out, err
}

// AddMember adds a user to a conversation as a plain member. Someone added
// later never receives earlier history.
func (c *Client) AddMember(ctx context.Context, conversationID, userID string) error {
	return c.do(ctx, request{method: http.MethodPost, path: "/v1/conversations/" + url.PathEscape(conversationID) + "/members",
		body: map[string]string{"principalId": userID, "role": "MEMBER"}, idempotency: Key("add", conversationID, userID)}, nil)
}

// RemoveMember removes a user; removing someone who is not a member succeeds.
func (c *Client) RemoveMember(ctx context.Context, conversationID, userID string) error {
	err := c.do(ctx, request{method: http.MethodDelete, path: "/v1/conversations/" + url.PathEscape(conversationID) + "/members/" + url.PathEscape(userID)}, nil)
	if IsNotFound(err) {
		return nil
	}
	return err
}

// SetLifecycle moves a conversation to state (CLOSED, DELETED) at the given
// version. reason must be an UPPER_SNAKE_CASE code.
func (c *Client) SetLifecycle(ctx context.Context, id string, version int64, state, reason string) (Conversation, error) {
	var out Conversation
	err := c.do(ctx, request{method: http.MethodPatch, path: "/v1/conversations/" + url.PathEscape(id),
		body: map[string]any{"expectedVersion": version, "lifecycleState": state, "reason": reason}}, &out)
	return out, err
}

// ---- calls ----

// Call is the part of a CF Meet call this service uses.
type Call struct {
	ID      string `json:"callId"`
	State   string `json:"state"`
	Kind    string `json:"kind"`
	Version int64  `json:"version"`
	// InitiatorSessionID is the caller's session, set only when the call is
	// placed. The caller's device needs it to fetch its media credential.
	InitiatorSessionID string `json:"-"`
}

// Terminal reports whether the call has finished.
func (c Call) Terminal() bool {
	switch c.State {
	// ENDING is already on its way out; stopping it again would only conflict.
	case "ENDING", "ENDED", "DECLINED", "BUSY", "NO_ANSWER", "FAILED", "CANCELLED":
		return true
	}
	return false
}

// Ringing reports whether the call has not been answered yet.
func (c Call) Ringing() bool {
	switch c.State {
	case "REQUESTED", "AUTHORIZED", "RESOLVING", "ROUTING", "DIALING", "RINGING":
		return true
	}
	return false
}

// PlaceVoiceCall rings callee from caller's endpoint. Calls are VOICE only:
// nothing in this service can switch one to video.
func (c *Client) PlaceVoiceCall(ctx context.Context, requestKey, callerUserID, callerEndpointID, calleeUserID, callerName string) (Call, error) {
	body := map[string]any{"kind": "VOICE", "initiatorPrincipalId": callerUserID, "initiatorEndpointId": callerEndpointID,
		"targetPrincipalIds": []string{calleeUserID}, "initiatorDisplayName": callerName}
	var out struct {
		Call               Call   `json:"call"`
		InitiatorSessionID string `json:"initiatorSessionId"`
	}
	err := c.do(ctx, request{method: http.MethodPost, path: "/v1/calls", body: body, idempotency: Key("call", requestKey)}, &out)
	if err == nil && out.Call.ID == "" {
		err = errors.New("cfmeet: call response has no id")
	}
	out.Call.InitiatorSessionID = out.InitiatorSessionID
	return out.Call, err
}

// GetCall reads a call.
func (c *Client) GetCall(ctx context.Context, id string) (Call, error) {
	var out Call
	err := c.do(ctx, request{method: http.MethodGet, path: "/v1/calls/" + url.PathEscape(id)}, &out)
	return out, err
}

// StopCall ends an answered call or cancels a ringing one at its current
// version. A call that already finished is left alone.
func (c *Client) StopCall(ctx context.Context, call Call) error {
	if call.Terminal() {
		return nil
	}
	action := "end"
	if call.Ringing() {
		action = "cancel"
	}
	return c.do(ctx, request{method: http.MethodPost, path: "/v1/calls/" + url.PathEscape(call.ID) + "/" + action,
		body: map[string]any{"expectedVersion": call.Version}, idempotency: Key("stop", call.ID, fmt.Sprint(call.Version))}, nil)
}
