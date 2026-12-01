// Package http is the fleet web app's chat with its drivers: the company's
// staff chat and call drivers as the company, about one assignment each.
// Staff need driver_chat.use; communication-service then only reaches the
// chats the company is in, and records which staff member did what.
package http

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetchat"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
)

// PermissionUse lets staff chat with and call the company's drivers.
const PermissionUse = "driver_chat.use"

// Client is the subset of commcontract.Client the fleet app needs.
type Client interface {
	IssueSession(ctx context.Context, r commcontract.SessionRequest) (commcontract.Session, error)
	Threads(ctx context.Context, actorType, actorID string) ([]commcontract.Thread, error)
	PlaceCall(ctx context.Context, threadID string, r commcontract.CallRequest) (commcontract.CallResult, error)
	EndCall(ctx context.Context, callID string, r commcontract.EndCallRequest) error
}

// Handler serves the driver chat routes.
type Handler struct {
	client     Client
	authorizer *accesscontrol.Authorizer
	db         database.Querier
}

// NewHandler builds the handler; a nil client leaves the routes unmounted.
func NewHandler(client Client, authorizer *accesscontrol.Authorizer, db database.Querier) *Handler {
	return &Handler{client: client, authorizer: authorizer, db: db}
}

// Route is one driver chat route.
type Route struct {
	Method, Path, OperationID, Permission string
}

// TenantRoutes lists the corporate routes.
func (h *Handler) TenantRoutes() []Route {
	return []Route{
		{"POST", "/driver-chat/session", "openDriverChatSession", PermissionUse},
		{"GET", "/driver-chat/threads", "listDriverChats", PermissionUse},
		{"POST", "/driver-chat/threads/:threadId/calls", "callDriver", PermissionUse},
		{"POST", "/driver-chat/calls/:callId/end", "endDriverCall", PermissionUse},
	}
}

// RegisterTenantRoutes mounts the routes on the corporate group.
func (h *Handler) RegisterTenantRoutes(group *gin.RouterGroup) {
	if h == nil || h.client == nil {
		return
	}
	handlers := map[string]gin.HandlerFunc{
		"openDriverChatSession": h.session, "listDriverChats": h.threads,
		"callDriver": h.call, "endDriverCall": h.endCall,
	}
	for _, r := range h.TenantRoutes() {
		group.Handle(r.Method, r.Path, handlers[r.OperationID])
	}
}

// admit checks the staff member may use driver chat for their company.
func (h *Handler) admit(c *gin.Context) (tenant.Context, bool) {
	t, ok := middleware.TenantFromGin(c)
	if !ok || t.OrganizationID == "" || !commcontract.ValidRef(t.OrganizationID) {
		respond.Error(c, apperrors.Forbidden("Organization scope is required.", nil))
		return t, false
	}
	if h.authorizer == nil {
		respond.Error(c, apperrors.Forbidden("Permission denied.", nil))
		return t, false
	}
	version, _ := c.Get(middleware.TenantRoleVersionKey)
	roleVersion, _ := version.(int64)
	if roleVersion < 1 {
		roleVersion = 1
	}
	if _, err := h.authorizer.RequireScoped(c.Request.Context(), t, roleVersion, PermissionUse); err != nil {
		respond.Error(c, err)
		return t, false
	}
	return t, true
}

func operator(t tenant.Context) string {
	if commcontract.ValidRef(t.OrganizationUserID) {
		return t.OrganizationUserID
	}
	return ""
}

func (h *Handler) session(c *gin.Context) {
	t, ok := h.admit(c)
	if !ok {
		return
	}
	var legal, trading string
	if err := h.db.QueryRow(c.Request.Context(), `SELECT legal_name, COALESCE(trading_name, '') FROM fleet_partner_organizations WHERE id = $1`, t.OrganizationID).Scan(&legal, &trading); err != nil {
		respond.Error(c, apperrors.Unavailable("Chat is unavailable right now. Please try again.", err))
		return
	}
	s, err := h.client.IssueSession(c.Request.Context(), commcontract.SessionRequest{
		ActorType: commcontract.ActorFleetManager, ActorID: t.OrganizationID, DisplayName: fleetchat.CompanyName(trading, legal), OperatorRef: operator(t),
	})
	if err != nil {
		respond.Error(c, chatError(err))
		return
	}
	// The body carries a token.
	c.Header("Cache-Control", "no-store")
	respond.JSON(c, http.StatusCreated, gin.H{"userToken": s.UserToken, "userId": s.UserID, "expiresAt": s.ExpiresAt})
}

func (h *Handler) threads(c *gin.Context) {
	t, ok := h.admit(c)
	if !ok {
		return
	}
	list, err := h.client.Threads(c.Request.Context(), commcontract.ActorFleetManager, t.OrganizationID)
	if err != nil {
		respond.Error(c, chatError(err))
		return
	}
	rows := make([]gin.H, 0, len(list))
	for _, th := range list {
		row := gin.H{
			"threadId": th.ThreadID, "kind": th.Kind, "reference": th.SourceRef, "title": th.Title, "state": th.State,
			"closeReason": th.CloseReason, "closedAt": th.ClosedAt, "conversationId": th.ConversationID,
			"canMessage": th.CanMessage, "canCall": th.CanCall, "counterpartUserId": th.CounterpartUserID, "support": th.Support,
		}
		if th.Counterpart != nil {
			row["counterpartName"], row["counterpartRole"] = th.Counterpart.DisplayName, th.Counterpart.Slot
		}
		rows = append(rows, row)
	}
	c.Header("Cache-Control", "no-store")
	respond.OK(c, gin.H{"threads": rows})
}

func (h *Handler) call(c *gin.Context) {
	t, ok := h.admit(c)
	if !ok {
		return
	}
	var in struct {
		EndpointID string `json:"endpointId"`
		RequestKey string `json:"requestKey"`
	}
	if err := c.ShouldBindJSON(&in); err != nil {
		respond.Error(c, apperrors.BadRequest("Request body must be JSON with endpointId and requestKey.", err))
		return
	}
	out, err := h.client.PlaceCall(c.Request.Context(), strings.TrimSpace(c.Param("threadId")), commcontract.CallRequest{
		ActorType: commcontract.ActorFleetManager, ActorID: t.OrganizationID, OperatorRef: operator(t),
		EndpointID: strings.TrimSpace(in.EndpointID), RequestKey: strings.TrimSpace(in.RequestKey),
	})
	if err != nil {
		respond.Error(c, chatError(err))
		return
	}
	respond.JSON(c, http.StatusCreated, gin.H{"callId": out.CallID, "state": out.State, "sessionId": out.SessionID})
}

func (h *Handler) endCall(c *gin.Context) {
	t, ok := h.admit(c)
	if !ok {
		return
	}
	if err := h.client.EndCall(c.Request.Context(), strings.TrimSpace(c.Param("callId")), commcontract.EndCallRequest{
		ActorType: commcontract.ActorFleetManager, ActorID: t.OrganizationID, OperatorRef: operator(t),
	}); err != nil {
		respond.Error(c, chatError(err))
		return
	}
	respond.OK(c, gin.H{"ended": true})
}

func chatError(err error) error {
	var refusal *commcontract.Error
	if errors.As(err, &refusal) {
		if refusal.Status == http.StatusForbidden {
			// communication-service refusing this service is a configuration
			// fault, not something the staff member did.
			return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
		}
		return apperrors.New(refusal.Status, apperrors.Code(strings.ToLower(refusal.Code)), refusal.Message, err)
	}
	if errors.Is(err, commcontract.ErrNotConfigured) {
		return apperrors.Unavailable("Chat is not available yet.", err)
	}
	return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
}
