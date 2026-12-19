// Package chat gives the dispatch rider app its chats and calls with the
// customer and the vendor of each delivery, on CF Meet through
// communication-service. Dispatch only authenticates the rider; which chats
// they are in is decided by communication-service from the delivery events,
// so a replaced rider loses access the moment the new one is assigned.
//
// Access is checked more strictly than the token's signature: the session
// must still be active and the account active, so signing out or a
// suspension cuts chat off at once rather than when the access token expires.
package chat

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	authhttp "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/http"
	authmodels "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/models"
	authusecases "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// Client is the subset of commcontract.Client the rider app needs.
type Client interface {
	IssueSession(ctx context.Context, r commcontract.SessionRequest) (commcontract.Session, error)
	Threads(ctx context.Context, actorType, actorID string) ([]commcontract.Thread, error)
	PlaceCall(ctx context.Context, threadID string, r commcontract.CallRequest) (commcontract.CallResult, error)
	EndCall(ctx context.Context, callID string, r commcontract.EndCallRequest) error
}

// Sessions reads a rider session.
type Sessions interface {
	GetByID(ctx context.Context, id string) (authmodels.Session, bool, error)
}

// Identities reads a rider account.
type Identities interface {
	GetByID(ctx context.Context, id string) (authmodels.Identity, bool, error)
}

// Names returns a rider's full name; empty when unknown.
type Names func(ctx context.Context, riderID string) (string, error)

// Service is the rider chat use cases.
type Service struct {
	Client     Client
	Sessions   Sessions
	Identities Identities
	Names      Names
	// Photos signs the rider's chat photo link; nil keeps initials.
	Photos *PhotoLinks
	Now    func() time.Time
}

var (
	errUnavailable = apperrors.Unavailable("Chat is not available yet.", nil)
	errSignedOut   = apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
	errRestricted  = apperrors.Forbidden("Chat is not available on this account.", nil)
)

type rider struct{ id, name string }

func (s *Service) admit(ctx context.Context, riderID, sessionID string) (rider, error) {
	if s == nil || s.Client == nil {
		return rider{}, errUnavailable
	}
	riderID = strings.TrimSpace(riderID)
	if !commcontract.ValidRef(riderID) {
		return rider{}, errSignedOut
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	session, found, err := s.Sessions.GetByID(ctx, sessionID)
	if err != nil {
		return rider{}, apperrors.Unavailable("Chat is temporarily unavailable.", err)
	}
	if !found || session.DispatchRiderID != riderID || !session.IsActive(now()) {
		return rider{}, errSignedOut
	}
	identity, found, err := s.Identities.GetByID(ctx, riderID)
	if err != nil {
		return rider{}, apperrors.Unavailable("Chat is temporarily unavailable.", err)
	}
	if !found || identity.Status == authmodels.StatusDeleted {
		return rider{}, errSignedOut
	}
	if identity.Status != authmodels.StatusActive {
		return rider{}, errRestricted
	}
	full := ""
	if s.Names != nil {
		// A name lookup fault only costs the rider their name in the chat.
		full, _ = s.Names(ctx, riderID)
	}
	return rider{id: riderID, name: displayName(full)}, nil
}

// displayName is what customers and vendors see: the first name only, as on
// the delivery itself, never a surname or phone number.
func displayName(full string) string {
	if parts := strings.Fields(full); len(parts) > 0 {
		if name, err := commcontract.CleanDisplayName(parts[0]); err == nil {
			return name
		}
	}
	return "Your rider"
}

func (s *Service) session(ctx context.Context, riderID, sessionID string) (commcontract.Session, error) {
	r, err := s.admit(ctx, riderID, sessionID)
	if err != nil {
		return commcontract.Session{}, err
	}
	return s.Client.IssueSession(ctx, commcontract.SessionRequest{ActorType: commcontract.ActorDispatch, ActorID: r.id, DisplayName: r.name,
		PhotoURL: s.Photos.Link(ctx, r.id)})
}

func (s *Service) threads(ctx context.Context, riderID, sessionID string) ([]commcontract.Thread, error) {
	r, err := s.admit(ctx, riderID, sessionID)
	if err != nil {
		return nil, err
	}
	return s.Client.Threads(ctx, commcontract.ActorDispatch, r.id)
}

func (s *Service) call(ctx context.Context, riderID, sessionID, threadID, endpointID, requestKey string) (commcontract.CallResult, error) {
	r, err := s.admit(ctx, riderID, sessionID)
	if err != nil {
		return commcontract.CallResult{}, err
	}
	return s.Client.PlaceCall(ctx, strings.TrimSpace(threadID), commcontract.CallRequest{
		ActorType: commcontract.ActorDispatch, ActorID: r.id, EndpointID: strings.TrimSpace(endpointID), RequestKey: strings.TrimSpace(requestKey),
	})
}

func (s *Service) endCall(ctx context.Context, riderID, sessionID, callID string) error {
	r, err := s.admit(ctx, riderID, sessionID)
	if err != nil {
		return err
	}
	return s.Client.EndCall(ctx, strings.TrimSpace(callID), commcontract.EndCallRequest{ActorType: commcontract.ActorDispatch, ActorID: r.id})
}

// ProviderNames reads a rider's full name from the providers table.
func ProviderNames(db *pgxpool.Pool) Names {
	return func(ctx context.Context, riderID string) (string, error) {
		var name string
		err := db.QueryRow(ctx, `SELECT COALESCE(full_name,'') FROM providers WHERE id=$1::uuid`, riderID).Scan(&name)
		if errors.Is(err, pgx.ErrNoRows) {
			return "", nil
		}
		return name, err
	}
}

// ---- HTTP ----

// Register mounts the rider chat routes under /api/v1/provider/chat.
func Register(engine *gin.Engine, tokens *authusecases.TokenUsecase, s *Service) {
	if engine == nil || tokens == nil || s == nil {
		return
	}
	g := engine.Group("/api/v1/provider/chat")
	g.Use(authhttp.DispatchRiderAuthRequired(tokens), func(c *gin.Context) {
		if authhttp.Role(c) != authmodels.RoleDispatchProvider {
			httpx.Abort(c, apperrors.Forbidden("This route is only available to dispatch providers.", nil))
			return
		}
		c.Next()
	})
	g.POST("/session", func(c *gin.Context) {
		out, err := s.session(c.Request.Context(), authhttp.DispatchRiderID(c), authhttp.SessionID(c))
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		// The body carries a token.
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"user_token": out.UserToken, "user_id": out.UserID, "expires_at": out.ExpiresAt}})
	})
	g.GET("/threads", func(c *gin.Context) {
		list, err := s.threads(c.Request.Context(), authhttp.DispatchRiderID(c), authhttp.SessionID(c))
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
		var in struct {
			EndpointID string `json:"endpoint_id"`
			RequestKey string `json:"request_key"`
		}
		if err := c.ShouldBindJSON(&in); err != nil {
			httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with endpoint_id and request_key.", err))
			return
		}
		out, err := s.call(c.Request.Context(), authhttp.DispatchRiderID(c), authhttp.SessionID(c), c.Param("threadId"), in.EndpointID, in.RequestKey)
		if err != nil {
			httpx.Abort(c, httpError(err))
			return
		}
		c.JSON(http.StatusCreated, gin.H{"success": true, "data": gin.H{"call_id": out.CallID, "state": out.State, "session_id": out.SessionID}})
	})
	g.POST("/calls/:callId/end", func(c *gin.Context) {
		if err := s.endCall(c.Request.Context(), authhttp.DispatchRiderID(c), authhttp.SessionID(c), c.Param("callId")); err != nil {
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
			// communication-service refusing Dispatch itself is a
			// configuration fault, not something the rider did.
			return apperrors.Unavailable("Chat is unavailable right now. Please try again.", err)
		}
		return apperrors.New(refusal.Status, apperrors.Code(strings.ToLower(refusal.Code)), refusal.Message, err)
	}
	if errors.Is(err, commcontract.ErrNotConfigured) {
		return errUnavailable
	}
	return err
}
