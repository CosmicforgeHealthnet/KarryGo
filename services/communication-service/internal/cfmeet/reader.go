package cfmeet

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

// Reading a conversation's history. CF Meet shows a member only what was sent
// after they joined, so support reads a chat through the account that has
// been in it from the start: the Karryam system user that owns every chat.
// That account's tokens stay inside this process.

// Device is a chat device of a user: the client token reads conversations.
type Device struct {
	PrincipalID string    `json:"principalId"`
	DeviceID    string    `json:"sessionDeviceId"`
	ClientToken string    `json:"clientToken"`
	ExpiresAt   time.Time `json:"clientTokenExpiresAt"`
}

// OpenChatDevice exchanges a user token for a chat device. installationID
// keeps one device per installation, so repeated opens reuse it.
func (c *Client) OpenChatDevice(ctx context.Context, userToken, installationID string) (Device, error) {
	var out Device
	err := c.do(ctx, request{method: http.MethodPost, path: "/v1/messaging/user-sessions", auth: "Bearer " + userToken,
		body: map[string]string{"installationId": installationID}, idempotency: fresh("device")}, &out)
	if err == nil && out.ClientToken == "" {
		err = errors.New("cfmeet: device response has no client token")
	}
	return out, err
}

// Message is one message as stored. Karryam chats are MANAGED, so the text
// is in Managed.Text.
type Message struct {
	ID            string   `json:"messageId"`
	Sequence      int64    `json:"sequence"`
	SenderID      string   `json:"senderPrincipalId"`
	CreatedAt     string   `json:"createdAt"`
	ReplyToID     string   `json:"replyToMessageId,omitempty"`
	AttachmentIDs []string `json:"attachmentIds"`
	Lifecycle     string   `json:"lifecycle"`
	Managed       struct {
		Text         string `json:"text"`
		Presentation string `json:"presentation"`
	} `json:"managed"`
}

// Messages lists a conversation's messages newest first, older than
// beforeSequence (the newest when it is 0).
func (c *Client) Messages(ctx context.Context, clientToken, conversationID string, beforeSequence int64, limit int) ([]Message, error) {
	// CF Meet pages newest-first only below a sequence; without one it starts
	// from the oldest. The apps ask for "below everything" the same way.
	if beforeSequence <= 0 {
		beforeSequence = 1 << 31
	}
	q := url.Values{"limit": {strconv.Itoa(limit)}, "beforeSequence": {strconv.FormatInt(beforeSequence, 10)}}
	var out struct {
		Messages []Message `json:"messages"`
	}
	err := c.do(ctx, request{method: http.MethodGet, path: "/v1/conversations/" + url.PathEscape(conversationID) + "/messages?" + q.Encode(),
		auth: "CF-Client-Token " + clientToken}, &out)
	return out.Messages, err
}

// Attachment is a file in a conversation.
type Attachment struct {
	ID        string `json:"attachmentId"`
	Kind      string `json:"kind"`
	MediaType string `json:"mediaType"`
	FileName  string `json:"fileName"`
	Media     struct {
		DurationMs int64 `json:"durationMs"`
	} `json:"media"`
}

// AttachmentLink is a short-lived download address for one attachment.
type AttachmentLink struct {
	Attachment
	URL       string    `json:"url"`
	ExpiresAt time.Time `json:"expiresAt"`
}

// AttachmentDownload describes an attachment and grants a short-lived link
// to it.
func (c *Client) AttachmentDownload(ctx context.Context, clientToken, conversationID, attachmentID string) (AttachmentLink, error) {
	base := "/v1/conversations/" + url.PathEscape(conversationID) + "/attachments/" + url.PathEscape(attachmentID)
	var out AttachmentLink
	if err := c.do(ctx, request{method: http.MethodGet, path: base, auth: "CF-Client-Token " + clientToken}, &out.Attachment); err != nil {
		return AttachmentLink{}, err
	}
	var grant struct {
		URL       string    `json:"url"`
		ExpiresAt time.Time `json:"expiresAt"`
	}
	// A grant is single-purpose and short-lived; never replay an old one.
	if err := c.do(ctx, request{method: http.MethodPost, path: base + "/download-grants", auth: "CF-Client-Token " + clientToken, body: map[string]any{}, idempotency: fresh("grant")}, &grant); err != nil {
		return AttachmentLink{}, err
	}
	if grant.URL == "" {
		return AttachmentLink{}, errors.New("cfmeet: download grant has no url")
	}
	out.URL, out.ExpiresAt = grant.URL, grant.ExpiresAt
	return out, nil
}

// fresh is an Idempotency-Key for a request that must never replay an
// earlier answer (a new device secret, a new download grant).
func fresh(op string) string {
	return Key(op, strconv.FormatInt(time.Now().UnixNano(), 10))
}
