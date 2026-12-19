package orders

// Vendor app chat: a branch's staff chat with and call their customers as the
// branch. Vendor Service authenticates the staff member (session, suspension)
// and checks they may manage orders at the branch; communication-service then
// only lets the branch reach chats it is a member of.

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/vendor-service/internal/platform/customermedia"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// ChatClient is the subset of commcontract.Client the vendor app needs.
type ChatClient interface {
	IssueSession(ctx context.Context, r commcontract.SessionRequest) (commcontract.Session, error)
	Threads(ctx context.Context, actorType, actorID string) ([]commcontract.Thread, error)
	PlaceCall(ctx context.Context, threadID string, r commcontract.CallRequest) (commcontract.CallResult, error)
	EndCall(ctx context.Context, callID string, r commcontract.EndCallRequest) error
}

// SetChatClient turns on vendor app chat. Without it the chat routes answer
// that chat is unavailable.
func (s *Service) SetChatClient(c ChatClient) {
	if s != nil {
		s.chat = c
	}
}

var errRiderChatForbidden = errors.New("rider chat forbidden")

var errChatUnavailable = apperrors.Unavailable("Chat is not available yet.", nil)

// chatBranch checks the staff member may manage orders at branchID and that
// the branch is their business's, and returns the branch's chat name.
func (s *Service) chatBranch(ctx context.Context, actor Actor, branchID string) (string, error) {
	if s.chat == nil {
		return "", errChatUnavailable
	}
	branchID = strings.TrimSpace(branchID)
	if !commcontract.ValidRef(branchID) {
		return "", apperrors.BadRequest("branch_id is required.", nil)
	}
	scope, err := s.authorize(ctx, actor, PermOrdersManage)
	if err != nil {
		return "", err
	}
	if !scope.Covers(branchID) {
		return "", ErrForbidden
	}
	lookup := s.store.branchChatName
	if s.chatBranchName != nil {
		lookup = s.chatBranchName
	}
	return lookup(ctx, actor.VendorID, branchID)
}

// ChatSession issues a chat session for the branch, recorded against the staff
// member using it.
func (s *Service) ChatSession(ctx context.Context, actor Actor, branchID string) (commcontract.Session, error) {
	name, err := s.chatBranch(ctx, actor, branchID)
	if err != nil {
		return commcontract.Session{}, err
	}
	return s.chat.IssueSession(ctx, commcontract.SessionRequest{
		ActorType: commcontract.ActorVendorBranch, ActorID: strings.TrimSpace(branchID), DisplayName: name, OperatorRef: actor.StaffID,
		PhotoURL: s.branchChatPhoto(ctx, actor.VendorID, strings.TrimSpace(branchID)),
	})
}

// ChatThreads lists the branch's chats.
func (s *Service) ChatThreads(ctx context.Context, actor Actor, branchID string) ([]commcontract.Thread, error) {
	if _, err := s.chatBranch(ctx, actor, branchID); err != nil {
		return nil, err
	}
	return s.chat.Threads(ctx, commcontract.ActorVendorBranch, strings.TrimSpace(branchID))
}

// ChatCall rings the customer of one of the branch's open chats.
func (s *Service) ChatCall(ctx context.Context, actor Actor, branchID, threadID, endpointID, requestKey string) (commcontract.CallResult, error) {
	if _, err := s.chatBranch(ctx, actor, branchID); err != nil {
		return commcontract.CallResult{}, err
	}
	return s.chat.PlaceCall(ctx, strings.TrimSpace(threadID), commcontract.CallRequest{
		ActorType: commcontract.ActorVendorBranch, ActorID: strings.TrimSpace(branchID), OperatorRef: actor.StaffID,
		EndpointID: strings.TrimSpace(endpointID), RequestKey: strings.TrimSpace(requestKey),
	})
}

// ChatEndCall hangs up a call the branch is on.
func (s *Service) ChatEndCall(ctx context.Context, actor Actor, branchID, callID string) error {
	if _, err := s.chatBranch(ctx, actor, branchID); err != nil {
		return err
	}
	return s.chat.EndCall(ctx, strings.TrimSpace(callID), commcontract.EndCallRequest{
		ActorType: commcontract.ActorVendorBranch, ActorID: strings.TrimSpace(branchID), OperatorRef: actor.StaffID,
	})
}

// branchChatName returns a branch's chat name if it belongs to businessID.
func (s *Store) branchChatName(ctx context.Context, businessID, branchID string) (string, error) {
	if s == nil || s.db == nil {
		return "", ErrDependencyMissing
	}
	var branch, brand string
	err := s.db.QueryRow(ctx, `
		SELECT b.display_name, COALESCE(br.display_name, '')
		  FROM vendor_branches b
		  LEFT JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = b.business_id
		 WHERE b.id = $1 AND b.business_id = $2`, branchID, businessID).Scan(&branch, &brand)
	if errors.Is(err, pgx.ErrNoRows) {
		// Another business's branch looks exactly like a missing one.
		return "", ErrForbidden
	}
	if err != nil {
		return "", err
	}
	return BranchChatName(brand, branch), nil
}

// branchChatPhoto is the branch's brand logo as customers' apps load it, or
// "" when there is none. A failed lookup only costs the photo.
func (s *Service) branchChatPhoto(ctx context.Context, businessID, branchID string) string {
	if s.store == nil || s.store.db == nil {
		return ""
	}
	var raw []byte
	err := s.store.db.QueryRow(ctx, `
		SELECT COALESCE(br.media_refs, '[]'::jsonb)
		  FROM vendor_branches b
		  JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = b.business_id
		 WHERE b.id = $1 AND b.business_id = $2`, branchID, businessID).Scan(&raw)
	if err != nil {
		return ""
	}
	var refs []struct {
		Kind     string `json:"kind"`
		MediaRef string `json:"media_ref"`
	}
	if json.Unmarshal(raw, &refs) != nil {
		return ""
	}
	for _, r := range refs {
		if r.Kind == "LOGO" {
			if u, err := commcontract.CleanPhotoURL(customermedia.URL(r.MediaRef)); err == nil {
				return u
			}
		}
	}
	return ""
}

// ---- HTTP ----

func chatHTTPError(err error) error {
	var refusal *commcontract.Error
	if errors.As(err, &refusal) {
		if refusal.Status == http.StatusForbidden {
			// communication-service refusing Vendor Service itself is a
			// configuration fault, not something the staff member did.
			return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
		}
		return apperrors.New(refusal.Status, apperrors.Code(strings.ToLower(refusal.Code)), refusal.Message, err)
	}
	if errors.Is(err, commcontract.ErrNotConfigured) {
		return errChatUnavailable
	}
	if errors.Is(err, errRiderChatForbidden) {
		return apperrors.Forbidden("Only riders can use rider chat.", err)
	}
	if errors.Is(err, ErrForbidden) {
		return apperrors.Forbidden("You cannot use chat for this branch.", err)
	}
	return orderHTTPError(err)
}

type chatSessionRequest struct {
	BranchID string `json:"branch_id"`
}

type chatCallRequest struct {
	BranchID   string `json:"branch_id"`
	EndpointID string `json:"endpoint_id"`
	RequestKey string `json:"request_key"`
}

func (h *Handler) chatSession(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in chatSessionRequest
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	session, err := h.service.ChatSession(c.Request.Context(), actor, in.BranchID)
	if err != nil {
		httpx.RespondError(c, chatHTTPError(err))
		return
	}
	// The body carries a token.
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{
		"user_token": session.UserToken, "user_id": session.UserID, "expires_at": session.ExpiresAt,
	}})
}

func (h *Handler) chatThreads(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	threads, err := h.service.ChatThreads(c.Request.Context(), actor, c.Query("branch_id"))
	if err != nil {
		httpx.RespondError(c, chatHTTPError(err))
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"threads": chatThreadRows(threads)}})
}

func (h *Handler) chatCall(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in chatCallRequest
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	call, err := h.service.ChatCall(c.Request.Context(), actor, in.BranchID, c.Param("threadId"), in.EndpointID, in.RequestKey)
	if err != nil {
		httpx.RespondError(c, chatHTTPError(err))
		return
	}
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"call_id": call.CallID, "state": call.State, "session_id": call.SessionID}})
}

type chatEndCallRequest struct {
	BranchID string `json:"branch_id"`
}

func (h *Handler) chatEndCall(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in chatEndCallRequest
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	if err := h.service.ChatEndCall(c.Request.Context(), actor, in.BranchID, c.Param("callId")); err != nil {
		httpx.RespondError(c, chatHTTPError(err))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"ended": true}})
}

// chatThreadRows is the app's view of a list of chats.
func chatThreadRows(threads []commcontract.Thread) []gin.H {
	out := make([]gin.H, 0, len(threads))
	for _, t := range threads {
		// reference is what the chat is about: the vendor order for a
		// customer or Karryam-rider chat, the delivery for an own-rider chat.
		row := gin.H{
			"thread_id": t.ThreadID, "kind": t.Kind, "reference": t.SourceRef, "vendor_order_id": t.SourceRef,
			"title": t.Title, "state": t.State,
			"close_reason": t.CloseReason, "closed_at": t.ClosedAt, "conversation_id": t.ConversationID,
			"can_message": t.CanMessage, "can_call": t.CanCall,
		}
		if t.Counterpart != nil {
			row["counterpart_name"], row["counterpart_role"] = t.Counterpart.DisplayName, t.Counterpart.Slot
			if t.Counterpart.PhotoURL != "" {
				row["counterpart_photo_url"] = t.Counterpart.PhotoURL
			}
			row["customer_name"] = t.Counterpart.DisplayName
		}
		for k, v := range t.AppFields() {
			row[k] = v
		}
		out = append(out, row)
	}
	return out
}

// RegisterVendorChatRoutes mounts the vendor app chat surface on the
// authenticated staff group. It is separate from the order surface: chat is a
// channel about orders, not an order command.
func RegisterVendorChatRoutes(root *gin.RouterGroup, service *Service, enabled bool) {
	if root == nil || service == nil || !enabled {
		return
	}
	handler := NewHandler(service)
	group := root.Group("/chat")
	group.POST("/session", handler.chatSession)
	group.GET("/threads", handler.chatThreads)
	group.POST("/threads/:threadId/calls", handler.chatCall)
	group.POST("/calls/:callId/end", handler.chatEndCall)
	// The staff member's own chats as a rider.
	rider := group.Group("/rider")
	rider.POST("/session", handler.riderChatSession)
	rider.GET("/threads", handler.riderChatThreads)
	rider.POST("/threads/:threadId/calls", handler.riderChatCall)
	rider.POST("/calls/:callId/end", handler.riderChatEndCall)
}
