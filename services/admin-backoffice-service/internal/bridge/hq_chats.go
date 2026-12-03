package bridge

// HQ support in Karryam chats (karryam.support-chats.v1). A verified HQ
// support agent, for a support case, finds the chats of an order, delivery,
// booking or trip, reads their history, opens their files, and joins or
// leaves an open chat, and puts a chat on legal hold so it is never deleted. communication-service owns the chats and keeps its own
// append-only log of every access; the bridge audits each request as for
// every HQ route. The agent is always the verified staff subject: nothing in
// the request names who acts.

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/security"
	"cosmicforge/logistics/shared/go/commcontract"
)

// SupportChats is the subset of commcontract.Client the bridge uses.
type SupportChats interface {
	SupportThreads(ctx context.Context, a commcontract.SupportAgent, reference string) (json.RawMessage, error)
	SupportMessages(ctx context.Context, a commcontract.SupportAgent, threadID string, before int64, limit int) (json.RawMessage, error)
	SupportAttachment(ctx context.Context, a commcontract.SupportAgent, threadID, attachmentID string) (json.RawMessage, error)
	SupportJoin(ctx context.Context, a commcontract.SupportAgent, threadID string, minutes int) (json.RawMessage, error)
	SupportLeave(ctx context.Context, a commcontract.SupportAgent, threadID string) error
	SupportLegalHold(ctx context.Context, a commcontract.SupportAgent, threadID string, hold bool) error
}

// ConfigureSupportChats turns on the hq.chats.* routes. ConfigureHQ must run
// first, with the SupportChats flag.
func (b *Bridge) ConfigureSupportChats(client SupportChats) error {
	if client == nil || b.supportChats != nil || b.hqOps == nil || !b.hqFlags.SupportChats {
		return errors.New("invalid HQ support chat configuration")
	}
	b.supportChats = client
	return nil
}

// hqChat runs one hq.chats.* route. It answers the result, or the HTTP status
// and error code to fail with.
func (b *Bridge) hqChat(ctx context.Context, id, path string, actor security.Claims, in hqBody) (any, int, string) {
	if !security.Opaque(in.CaseReference) {
		return nil, 400, "invalid_command"
	}
	agent := commcontract.SupportAgent{ID: actor.Subject, CaseRef: in.CaseReference}
	var thread string
	if id != "hq.chats.find" {
		rest := strings.TrimPrefix(path, "/hq/support/chats/")
		parts := strings.Split(rest, "/")
		if len(parts) != 2 {
			return nil, 400, "invalid_reference"
		}
		var ok bool
		if thread, ok = pathID("/"+parts[0], "/", ""); !ok {
			return nil, 400, "invalid_reference"
		}
	}
	var result json.RawMessage
	var err error
	switch id {
	case "hq.chats.find":
		if !security.Opaque(in.Reference) {
			return nil, 400, "invalid_command"
		}
		result, err = b.supportChats.SupportThreads(ctx, agent, in.Reference)
	case "hq.chats.read":
		if in.Before < 0 || in.Limit < 0 || in.Limit > 100 {
			return nil, 400, "invalid_command"
		}
		result, err = b.supportChats.SupportMessages(ctx, agent, thread, in.Before, in.Limit)
	case "hq.chats.file":
		if _, ok := pathID("/"+in.AttachmentID, "/", ""); !ok {
			return nil, 400, "invalid_command"
		}
		result, err = b.supportChats.SupportAttachment(ctx, agent, thread, in.AttachmentID)
	case "hq.chats.join":
		if in.Minutes != 0 && (in.Minutes < 5 || in.Minutes > 240) {
			return nil, 400, "invalid_command"
		}
		result, err = b.supportChats.SupportJoin(ctx, agent, thread, in.Minutes)
	case "hq.chats.leave":
		err = b.supportChats.SupportLeave(ctx, agent, thread)
		result = json.RawMessage(`{"left":true}`)
	case "hq.chats.hold":
		if in.Hold == nil {
			return nil, 400, "invalid_command"
		}
		err = b.supportChats.SupportLegalHold(ctx, agent, thread, *in.Hold)
		result = json.RawMessage(`{"legalHold":false}`)
		if *in.Hold {
			result = json.RawMessage(`{"legalHold":true}`)
		}
	default:
		return nil, 404, "not_found"
	}
	if err != nil {
		status, code := chatFailure(err)
		return nil, status, code
	}
	return result, 0, ""
}

// chatFailure maps a communication-service refusal; its messages stay there.
func chatFailure(err error) (int, string) {
	var refusal *commcontract.Error
	if errors.As(err, &refusal) {
		switch refusal.Status {
		case http.StatusBadRequest:
			return 400, "invalid_command"
		case http.StatusNotFound:
			return 404, "not_found"
		case http.StatusConflict:
			return 409, "conflict"
		}
	}
	return 503, "owner_unavailable"
}
