// Package chat gives the customer app its chats and calls with vendors and
// riders, on CF Meet through communication-service. Customer Service only
// authenticates the person; communication-service decides which chats they
// are in.
//
// Chat access is checked more strictly than the token's signature: the
// session must still be active, the account not deleted and not blocked, so
// signing out or a suspension cuts chat off at once rather than when the
// access token expires.
package chat

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	authmodels "cosmicforge/logistics/services/customer-service/internal/features/auth/models"
	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// Client is the subset of commcontract.Client the customer app needs.
type Client interface {
	IssueSession(ctx context.Context, r commcontract.SessionRequest) (commcontract.Session, error)
	Threads(ctx context.Context, actorType, actorID string) ([]commcontract.Thread, error)
	PlaceCall(ctx context.Context, threadID string, r commcontract.CallRequest) (commcontract.CallResult, error)
	EndCall(ctx context.Context, callID string, r commcontract.EndCallRequest) error
}

// Sessions reads a customer session.
type Sessions interface {
	GetByID(ctx context.Context, id string) (authmodels.RefreshSession, error)
}

// Customers reads a customer.
type Customers interface {
	GetByID(ctx context.Context, id string) (profilemodels.Customer, error)
}

// Standing reports administrative blocks.
type Standing interface {
	LoginBlocked(ctx context.Context, customerID string) (bool, error)
}

// Service is the customer chat use cases.
type Service struct {
	Client    Client
	Sessions  Sessions
	Customers Customers
	Standing  Standing
	Now       func() time.Time
}

var (
	errUnavailable = apperrors.Unavailable("Chat is not available yet.", nil)
	errSignedOut   = apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
	errRestricted  = apperrors.Forbidden("Chat is not available on this account.", nil)
)

// person is an authenticated customer allowed to chat, with the name the
// other side sees.
type person struct {
	id, name, photo string
}

func (s *Service) admit(ctx context.Context, customerID, sessionID string) (person, error) {
	if s == nil || s.Client == nil {
		return person{}, errUnavailable
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	session, err := s.Sessions.GetByID(ctx, sessionID)
	if err != nil || session.CustomerID != customerID || !session.IsActive(now()) {
		return person{}, errSignedOut
	}
	customer, err := s.Customers.GetByID(ctx, customerID)
	if err != nil || customer.Status == profilemodels.StatusDeleted {
		return person{}, errSignedOut
	}
	if s.Standing != nil {
		blocked, err := s.Standing.LoginBlocked(ctx, customerID)
		if err != nil {
			return person{}, apperrors.Unavailable("Chat is temporarily unavailable.", err)
		}
		if blocked {
			return person{}, errRestricted
		}
	}
	photo := ""
	if customer.ProfilePhotoURL != nil {
		// Only a link the other side's app can open is shared.
		if u, err := commcontract.CleanPhotoURL(*customer.ProfilePhotoURL); err == nil {
			photo = u
		}
	}
	return person{id: customerID, name: displayName(customer.FirstName), photo: photo}, nil
}

// displayName is what vendors and riders see: the first name only, never a
// surname, phone number or email.
func displayName(first *string) string {
	if first != nil {
		if parts := strings.Fields(*first); len(parts) > 0 {
			if name, err := commcontract.CleanDisplayName(parts[0]); err == nil {
				return name
			}
		}
	}
	return "Customer"
}

func (s *Service) session(ctx context.Context, customerID, sessionID string) (commcontract.Session, error) {
	p, err := s.admit(ctx, customerID, sessionID)
	if err != nil {
		return commcontract.Session{}, err
	}
	return s.Client.IssueSession(ctx, commcontract.SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: p.id, DisplayName: p.name, PhotoURL: p.photo})
}

func (s *Service) threads(ctx context.Context, customerID, sessionID string) ([]commcontract.Thread, error) {
	p, err := s.admit(ctx, customerID, sessionID)
	if err != nil {
		return nil, err
	}
	return s.Client.Threads(ctx, commcontract.ActorCustomer, p.id)
}

func (s *Service) call(ctx context.Context, customerID, sessionID, threadID, endpointID, requestKey string) (commcontract.CallResult, error) {
	p, err := s.admit(ctx, customerID, sessionID)
	if err != nil {
		return commcontract.CallResult{}, err
	}
	return s.Client.PlaceCall(ctx, strings.TrimSpace(threadID), commcontract.CallRequest{
		ActorType: commcontract.ActorCustomer, ActorID: p.id, EndpointID: strings.TrimSpace(endpointID), RequestKey: strings.TrimSpace(requestKey),
	})
}

func (s *Service) endCall(ctx context.Context, customerID, sessionID, callID string) error {
	p, err := s.admit(ctx, customerID, sessionID)
	if err != nil {
		return err
	}
	return s.Client.EndCall(ctx, strings.TrimSpace(callID), commcontract.EndCallRequest{ActorType: commcontract.ActorCustomer, ActorID: p.id})
}

// ---- HTTP ----

// Register mounts the customer chat routes. signer verifies customer access
// tokens; the service then checks the session and account themselves.
func Register(root *gin.RouterGroup, s *Service, signer *sharedauth.TokenSigner) {
	if root == nil || s == nil || signer == nil {
		return
	}
	g := root.Group("/chat")
	g.Use(sharedauth.BearerMiddleware(signer, "customer", "customer"))
	g.POST("/session", func(c *gin.Context) {
		customerID, sessionID, ok := who(c)
		if !ok {
			return
		}
		out, err := s.session(c.Request.Context(), customerID, sessionID)
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"user_token": out.UserToken, "user_id": out.UserID, "expires_at": out.ExpiresAt}})
	})
	g.GET("/threads", func(c *gin.Context) {
		customerID, sessionID, ok := who(c)
		if !ok {
			return
		}
		list, err := s.threads(c.Request.Context(), customerID, sessionID)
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
	g.POST("/threads/:threadId/calls", func(c *gin.Context) {
		customerID, sessionID, ok := who(c)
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
		out, err := s.call(c.Request.Context(), customerID, sessionID, c.Param("threadId"), in.EndpointID, in.RequestKey)
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"call_id": out.CallID, "state": out.State, "session_id": out.SessionID}})
	})
	g.POST("/calls/:callId/end", func(c *gin.Context) {
		customerID, sessionID, ok := who(c)
		if !ok {
			return
		}
		if err := s.endCall(c.Request.Context(), customerID, sessionID, c.Param("callId")); err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"ended": true}})
	})
}

func who(c *gin.Context) (customerID, sessionID string, ok bool) {
	claims, found := sharedauth.ClaimsFromContext(c)
	if !found || claims.Subject == "" || claims.SessionID == "" {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return "", "", false
	}
	return claims.Subject, claims.SessionID, true
}

func httpError(err error) error {
	var refusal *commcontract.Error
	if errors.As(err, &refusal) {
		if refusal.Status == http.StatusForbidden {
			// communication-service refusing Customer Service is a
			// configuration fault, not something the customer did.
			return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
		}
		return apperrors.New(refusal.Status, apperrors.Code(strings.ToLower(refusal.Code)), refusal.Message, err)
	}
	if errors.Is(err, commcontract.ErrNotConfigured) {
		return errUnavailable
	}
	return err
}
