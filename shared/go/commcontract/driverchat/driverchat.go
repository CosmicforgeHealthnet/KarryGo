// Package driverchat is the driver app's chat and calls with customers and
// fleets, on CF Meet through communication-service, for any driver service
// (taxi, hauling). The service authenticates the driver and supplies Admit,
// which must check the session is still live and the account allowed to
// chat; communication-service then decides which chats the driver is in.
package driverchat

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// Client is the subset of commcontract.Client drivers need.
type Client interface {
	IssueSession(ctx context.Context, r commcontract.SessionRequest) (commcontract.Session, error)
	Threads(ctx context.Context, actorType, actorID string) ([]commcontract.Thread, error)
	PlaceCall(ctx context.Context, threadID string, r commcontract.CallRequest) (commcontract.CallResult, error)
	EndCall(ctx context.Context, callID string, r commcontract.EndCallRequest) error
}

// Admit checks the driver's session and account right now and returns the
// name others see (first name only). It returns an apperrors error to refuse.
type Admit func(ctx context.Context, driverID, sessionID string) (displayName string, err error)

// Who reads the authenticated driver and session from the request.
type Who func(c *gin.Context) (driverID, sessionID string, ok bool)

// Service is one driver service's chat.
type Service struct {
	Client Client
	// ActorType is the driver's commcontract actor type (taxi_driver, ...).
	ActorType string
	Admit     Admit
}

var errUnavailable = apperrors.Unavailable("Chat is not available yet.", nil)

func (s *Service) admit(ctx context.Context, driverID, sessionID string) (string, string, error) {
	if s == nil || s.Client == nil || s.Admit == nil {
		return "", "", errUnavailable
	}
	driverID = strings.TrimSpace(driverID)
	if !commcontract.ValidRef(driverID) {
		return "", "", apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
	}
	name, err := s.Admit(ctx, driverID, sessionID)
	if err != nil {
		return "", "", err
	}
	return driverID, FirstName(name), nil
}

// FirstName is the first word of a name if the chat contract accepts it,
// else "Your driver". Never a surname or phone number.
func FirstName(full string) string {
	if parts := strings.Fields(full); len(parts) > 0 {
		if name, err := commcontract.CleanDisplayName(parts[0]); err == nil {
			return name
		}
	}
	return "Your driver"
}

// Register mounts POST /session, GET /threads, POST /threads/:threadId/calls
// and POST /calls/:callId/end on group, which must already authenticate the
// driver.
func Register(group *gin.RouterGroup, s *Service, who Who) {
	if group == nil || s == nil || who == nil {
		return
	}
	group.POST("/session", func(c *gin.Context) {
		id, session, ok := who(c)
		if !ok {
			return
		}
		driver, name, err := s.admit(c.Request.Context(), id, session)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		out, err := s.Client.IssueSession(c.Request.Context(), commcontract.SessionRequest{ActorType: s.ActorType, ActorID: driver, DisplayName: name})
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		// The body carries a token.
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"user_token": out.UserToken, "user_id": out.UserID, "expires_at": out.ExpiresAt}})
	})
	group.GET("/threads", func(c *gin.Context) {
		id, session, ok := who(c)
		if !ok {
			return
		}
		driver, _, err := s.admit(c.Request.Context(), id, session)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		list, err := s.Client.Threads(c.Request.Context(), s.ActorType, driver)
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		rows := make([]gin.H, 0, len(list))
		for _, t := range list {
			row := gin.H{
				"thread_id": t.ThreadID, "kind": t.Kind, "reference": t.SourceRef, "title": t.Title, "state": t.State,
				"close_reason": t.CloseReason, "closed_at": t.ClosedAt, "conversation_id": t.ConversationID,
				"can_message": t.CanMessage, "can_call": t.CanCall,
			}
			if t.Counterpart != nil {
				row["counterpart_name"], row["counterpart_role"] = t.Counterpart.DisplayName, t.Counterpart.Slot
				if t.Counterpart.PhotoURL != "" {
					row["counterpart_photo_url"] = t.Counterpart.PhotoURL
				}
			}
			for k, v := range t.AppFields() {
				row[k] = v
			}
			rows = append(rows, row)
		}
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"threads": rows}})
	})
	group.POST("/threads/:threadId/calls", func(c *gin.Context) {
		id, session, ok := who(c)
		if !ok {
			return
		}
		var in struct {
			EndpointID string `json:"endpoint_id"`
			RequestKey string `json:"request_key"`
		}
		if err := c.ShouldBindJSON(&in); err != nil {
			httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with endpoint_id and request_key.", err))
			return
		}
		driver, _, err := s.admit(c.Request.Context(), id, session)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		out, err := s.Client.PlaceCall(c.Request.Context(), strings.TrimSpace(c.Param("threadId")), commcontract.CallRequest{
			ActorType: s.ActorType, ActorID: driver, EndpointID: strings.TrimSpace(in.EndpointID), RequestKey: strings.TrimSpace(in.RequestKey),
		})
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"call_id": out.CallID, "state": out.State, "session_id": out.SessionID}})
	})
	group.POST("/calls/:callId/end", func(c *gin.Context) {
		id, session, ok := who(c)
		if !ok {
			return
		}
		driver, _, err := s.admit(c.Request.Context(), id, session)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		if err := s.Client.EndCall(c.Request.Context(), strings.TrimSpace(c.Param("callId")), commcontract.EndCallRequest{ActorType: s.ActorType, ActorID: driver}); err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"ended": true}})
	})
}

func httpError(err error) error {
	var refusal *commcontract.Error
	if errors.As(err, &refusal) {
		if refusal.Status == http.StatusForbidden {
			// communication-service refusing this service is a configuration
			// fault, not something the driver did.
			return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
		}
		return apperrors.New(refusal.Status, apperrors.Code(strings.ToLower(refusal.Code)), refusal.Message, err)
	}
	if errors.Is(err, commcontract.ErrNotConfigured) {
		return errUnavailable
	}
	var app *apperrors.Error
	if errors.As(err, &app) {
		return err
	}
	return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
}
