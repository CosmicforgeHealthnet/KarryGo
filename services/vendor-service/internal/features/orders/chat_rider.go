package orders

// Rider chat in the vendor app: a branch's own rider chats with and calls the
// customer and the branch about the deliveries they carry. The rider acts as
// themselves (vendor_rider, their staff id), never as the branch, so they
// only reach chats they are the rider on. Replacing the rider takes them out
// of the chat at communication-service at once.

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// PermRiderExecute is the vendor rider role's permission
// (fulfilmentgroup.PermRiderExecute).
const PermRiderExecute = "vendor.delivery.execute_assigned"

// chatRider checks the staff member is one of the vendor's riders and
// returns the name they chat under.
func (s *Service) chatRider(ctx context.Context, actor Actor) (string, error) {
	if s.chat == nil {
		return "", errChatUnavailable
	}
	if !commcontract.ValidRef(actor.StaffID) {
		return "", ErrForbidden
	}
	if _, err := s.authorize(ctx, actor, PermRiderExecute); err != nil {
		return "", err
	}
	lookup := s.store.riderChatName
	if s.chatRiderName != nil {
		lookup = s.chatRiderName
	}
	return lookup(ctx, actor.VendorID)
}

// RiderChatSession issues the rider's own chat session.
func (s *Service) RiderChatSession(ctx context.Context, actor Actor) (commcontract.Session, error) {
	name, err := s.chatRider(ctx, actor)
	if err != nil {
		return commcontract.Session{}, err
	}
	return s.chat.IssueSession(ctx, commcontract.SessionRequest{
		ActorType: commcontract.ActorVendorRider, ActorID: actor.StaffID, DisplayName: name, OperatorRef: actor.StaffID,
	})
}

// RiderChatThreads lists the chats the staff member is the rider on.
func (s *Service) RiderChatThreads(ctx context.Context, actor Actor) ([]commcontract.Thread, error) {
	if _, err := s.chatRider(ctx, actor); err != nil {
		return nil, err
	}
	return s.chat.Threads(ctx, commcontract.ActorVendorRider, actor.StaffID)
}

// RiderChatCall rings the other side of one of the rider's open chats.
func (s *Service) RiderChatCall(ctx context.Context, actor Actor, threadID, endpointID, requestKey string) (commcontract.CallResult, error) {
	if _, err := s.chatRider(ctx, actor); err != nil {
		return commcontract.CallResult{}, err
	}
	return s.chat.PlaceCall(ctx, strings.TrimSpace(threadID), commcontract.CallRequest{
		ActorType: commcontract.ActorVendorRider, ActorID: actor.StaffID, OperatorRef: actor.StaffID,
		EndpointID: strings.TrimSpace(endpointID), RequestKey: strings.TrimSpace(requestKey),
	})
}

// RiderChatEndCall hangs up a call the rider is on.
func (s *Service) RiderChatEndCall(ctx context.Context, actor Actor, callID string) error {
	if _, err := s.chatRider(ctx, actor); err != nil {
		return err
	}
	return s.chat.EndCall(ctx, strings.TrimSpace(callID), commcontract.EndCallRequest{
		ActorType: commcontract.ActorVendorRider, ActorID: actor.StaffID, OperatorRef: actor.StaffID,
	})
}

// riderChatName names a vendor's rider by the business ("Mama Put rider"),
// as the delivery chats do; staff records hold no names.
func (s *Store) riderChatName(ctx context.Context, businessID string) (string, error) {
	if s == nil || s.db == nil {
		return "", ErrDependencyMissing
	}
	var name string
	err := s.db.QueryRow(ctx, `
		SELECT COALESCE(NULLIF(b.trading_name, ''),
		       (SELECT br.display_name FROM vendor_brands br WHERE br.business_id = b.id ORDER BY br.created_at, br.id LIMIT 1), '')
		  FROM vendor_businesses b WHERE b.id = $1`, businessID).Scan(&name)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrForbidden
	}
	if err != nil {
		return "", err
	}
	return riderDisplayName(name), nil
}

func riderDisplayName(business string) string {
	if base := strings.TrimSpace(business); base != "" {
		if name, err := commcontract.CleanDisplayName(base + " rider"); err == nil {
			return name
		}
	}
	return "Rider"
}

// ---- HTTP ----

type riderChatCallRequest struct {
	EndpointID string `json:"endpoint_id"`
	RequestKey string `json:"request_key"`
}

func (h *Handler) riderChatSession(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in struct{}
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	session, err := h.service.RiderChatSession(c.Request.Context(), actor)
	if err != nil {
		httpx.RespondError(c, riderChatHTTPError(err))
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{
		"user_token": session.UserToken, "user_id": session.UserID, "expires_at": session.ExpiresAt,
	}})
}

func (h *Handler) riderChatThreads(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	threads, err := h.service.RiderChatThreads(c.Request.Context(), actor)
	if err != nil {
		httpx.RespondError(c, riderChatHTTPError(err))
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"threads": chatThreadRows(threads)}})
}

func (h *Handler) riderChatCall(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in riderChatCallRequest
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	call, err := h.service.RiderChatCall(c.Request.Context(), actor, c.Param("threadId"), in.EndpointID, in.RequestKey)
	if err != nil {
		httpx.RespondError(c, riderChatHTTPError(err))
		return
	}
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"call_id": call.CallID, "state": call.State, "session_id": call.SessionID}})
}

func (h *Handler) riderChatEndCall(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	var in struct{}
	if err := strictJSON(c, &in); err != nil {
		httpx.RespondError(c, err)
		return
	}
	if err := h.service.RiderChatEndCall(c.Request.Context(), actor, c.Param("callId")); err != nil {
		httpx.RespondError(c, riderChatHTTPError(err))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"ended": true}})
}

func riderChatHTTPError(err error) error {
	if errors.Is(err, ErrForbidden) {
		return chatHTTPError(errRiderChatForbidden)
	}
	return chatHTTPError(err)
}
