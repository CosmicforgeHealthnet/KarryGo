// Package threadhttp exposes communication-service's routes. All of them are
// internal: Karryam services call them with a service signature after
// authenticating the person themselves. No app reaches this service directly.
package threadhttp

import (
	"io"
	"net/http"
	"sort"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/communication-service/internal/database"
	"cosmicforge/logistics/services/communication-service/internal/events"
	threadusecases "cosmicforge/logistics/services/communication-service/internal/features/threads/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

const maxBody = 1 << 20

// Options configures the routes.
type Options struct {
	Service     *threadusecases.Service
	Verifier    *serviceauth.Verifier
	NonceStore  database.Querier
	ActorOwners map[string][]string
}

// Register mounts /internal/communication/v1 on the root router. Every route
// needs a valid signature and an unused nonce; each also names its callers.
func Register(router *gin.Engine, o Options) {
	h := &handler{service: o.Service}
	group := router.Group("/internal/communication/v1")
	group.Use(serviceauth.Middleware(o.Verifier), events.RejectReplayedNonce(o.NonceStore))

	group.POST("/events", events.RequireCallers(producers()...), h.ingest)

	owners := make([]string, 0, len(o.ActorOwners))
	for caller := range o.ActorOwners {
		owners = append(owners, caller)
	}
	sort.Strings(owners)
	people := group.Group("", events.RequireCallers(owners...))
	people.POST("/sessions", h.session)
	people.GET("/threads", h.threads)
	people.POST("/threads/:threadId/calls", h.call)
	people.POST("/calls/:callId/end", h.endCall)
	people.POST("/accounts/revoke", h.revokeAccess)
	if callers := supportCallers(o.ActorOwners); len(callers) > 0 {
		support := group.Group("/support", events.RequireCallers(callers...))
		support.GET("/threads", h.supportThreads)
		support.GET("/threads/:threadId/messages", h.supportMessages)
		support.GET("/threads/:threadId/attachments/:attachmentId", h.supportAttachment)
		support.POST("/threads/:threadId/join", h.supportJoin)
		support.POST("/threads/:threadId/leave", h.supportLeave)
		support.POST("/threads/:threadId/legal-hold", h.supportLegalHold)
	}
}

// producers is every service the contract lets drive some thread kind.
func producers() []string {
	set := map[string]bool{}
	for _, kind := range commcontract.Kinds() {
		spec, _ := commcontract.Spec(kind)
		for _, p := range spec.Producers {
			set[p] = true
		}
	}
	out := make([]string, 0, len(set))
	for p := range set {
		out = append(out, p)
	}
	sort.Strings(out)
	return out
}

type handler struct {
	service *threadusecases.Service
}

func ok(c *gin.Context, status int, data any) {
	c.JSON(status, gin.H{"success": true, "data": data})
}

// ingest receives one relayed outbox event. A 2xx settles it for the relay;
// anything else makes the relay retry.
func (h *handler) ingest(c *gin.Context) {
	raw, err := io.ReadAll(io.LimitReader(c.Request.Body, maxBody+1))
	if err != nil {
		httpx.Abort(c, apperrors.BadRequest("Event body could not be read.", err))
		return
	}
	if len(raw) > maxBody {
		httpx.Abort(c, apperrors.BadRequest("Event body is too large.", nil))
		return
	}
	outcome, err := h.service.HandleEvent(c.Request.Context(), c.GetString("service_name"), raw)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusOK, gin.H{"status": outcome})
}

type sessionBody struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	DisplayName string `json:"displayName"`
	OperatorRef string `json:"operatorRef"`
	PhotoURL    string `json:"photoUrl"`
}

func (h *handler) session(c *gin.Context) {
	var b sessionBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with actorType, actorId and displayName.", err))
		return
	}
	s, err := h.service.IssueSession(c.Request.Context(), c.GetString("service_name"), threadusecases.SessionRequest{
		ActorType: b.ActorType, ActorID: b.ActorID, DisplayName: b.DisplayName, OperatorRef: b.OperatorRef,
		PhotoURL: b.PhotoURL,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	// The body carries a token; nothing on the way may keep it.
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusCreated, s)
}

func (h *handler) threads(c *gin.Context) {
	list, err := h.service.ListThreads(c.Request.Context(), c.GetString("service_name"), c.Query("actorType"), c.Query("actorId"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusOK, gin.H{"threads": list})
}

type callBody struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	OperatorRef string `json:"operatorRef"`
	EndpointID  string `json:"endpointId"`
	RequestKey  string `json:"requestKey"`
}

func (h *handler) call(c *gin.Context) {
	var b callBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with actorType, actorId, endpointId and requestKey.", err))
		return
	}
	r, err := h.service.PlaceCall(c.Request.Context(), c.GetString("service_name"), threadusecases.CallRequest{
		ThreadID: c.Param("threadId"), ActorType: b.ActorType, ActorID: b.ActorID, OperatorRef: b.OperatorRef, EndpointID: b.EndpointID, RequestKey: b.RequestKey,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusCreated, r)
}

type endCallBody struct {
	ActorType   string `json:"actorType"`
	ActorID     string `json:"actorId"`
	OperatorRef string `json:"operatorRef"`
}

func (h *handler) endCall(c *gin.Context) {
	var b endCallBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with actorType and actorId.", err))
		return
	}
	if err := h.service.EndCall(c.Request.Context(), c.GetString("service_name"), threadusecases.EndCallRequest{
		CallID: c.Param("callId"), ActorType: b.ActorType, ActorID: b.ActorID, OperatorRef: b.OperatorRef,
	}); err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusOK, gin.H{"ended": true})
}

type revokeBody struct {
	ActorType string `json:"actorType"`
	ActorID   string `json:"actorId"`
	Reason    string `json:"reason"`
}

// revokeAccess cuts a suspended, deactivated or deleted account off chat and
// calls at once.
func (h *handler) revokeAccess(c *gin.Context) {
	var b revokeBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with actorType and actorId.", err))
		return
	}
	if err := h.service.RevokeAccess(c.Request.Context(), c.GetString("service_name"), b.ActorType, b.ActorID, b.Reason); err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusOK, gin.H{"revoked": true})
}
