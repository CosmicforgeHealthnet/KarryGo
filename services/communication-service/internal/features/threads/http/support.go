package threadhttp

// Support routes: the admin back office, after authenticating an HQ support
// agent, finds, reads and joins chats for a support case. Every route names
// the agent and the case; the service logs each access.

import (
	"net/http"
	"sort"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"

	threadusecases "cosmicforge/logistics/services/communication-service/internal/features/threads/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

// supportCallers are the services that act for support agents.
func supportCallers(owners map[string][]string) []string {
	var out []string
	for caller, types := range owners {
		for _, t := range types {
			if t == commcontract.ActorSupport {
				out = append(out, caller)
			}
		}
	}
	sort.Strings(out)
	return out
}

func agentFromQuery(c *gin.Context) threadusecases.SupportAgent {
	return threadusecases.SupportAgent{ID: c.Query("agentId"), FirstName: c.Query("agentName"), CaseRef: c.Query("caseRef")}
}

func (h *handler) supportThreads(c *gin.Context) {
	list, err := h.service.SupportThreads(c.Request.Context(), c.GetString("service_name"), agentFromQuery(c), c.Query("reference"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusOK, gin.H{"threads": list})
}

func (h *handler) supportMessages(c *gin.Context) {
	before, _ := strconv.ParseInt(c.DefaultQuery("before", "0"), 10, 64)
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "50"))
	page, err := h.service.SupportTranscript(c.Request.Context(), c.GetString("service_name"), agentFromQuery(c), c.Param("threadId"), before, limit)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusOK, page)
}

func (h *handler) supportAttachment(c *gin.Context) {
	link, err := h.service.SupportAttachment(c.Request.Context(), c.GetString("service_name"), agentFromQuery(c), c.Param("threadId"), c.Param("attachmentId"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	// The body carries a short-lived download address.
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusOK, gin.H{
		"attachmentId": link.ID, "kind": link.Kind, "mediaType": link.MediaType, "fileName": link.FileName,
		"durationMs": link.Media.DurationMs, "url": link.URL, "expiresAt": link.ExpiresAt,
	})
}

type supportBody struct {
	AgentID   string `json:"agentId"`
	AgentName string `json:"agentName"`
	CaseRef   string `json:"caseRef"`
	// Minutes is how long a join lasts (5 to 240; 60 when omitted).
	Minutes int `json:"minutes"`
}

func (b supportBody) agent() threadusecases.SupportAgent {
	return threadusecases.SupportAgent{ID: b.AgentID, FirstName: b.AgentName, CaseRef: b.CaseRef}
}

func (h *handler) supportJoin(c *gin.Context) {
	var b supportBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with agentId, agentName and caseRef.", err))
		return
	}
	r, err := h.service.SupportJoin(c.Request.Context(), c.GetString("service_name"), b.agent(), c.Param("threadId"), time.Duration(b.Minutes)*time.Minute)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	// The body carries a token.
	c.Header("Cache-Control", "no-store")
	ok(c, http.StatusCreated, r)
}

type holdBody struct {
	AgentID string `json:"agentId"`
	CaseRef string `json:"caseRef"`
	Hold    *bool  `json:"hold"`
}

func (h *handler) supportLegalHold(c *gin.Context) {
	var b holdBody
	if err := c.ShouldBindJSON(&b); err != nil || b.Hold == nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with agentId, caseRef and hold.", err))
		return
	}
	a := threadusecases.SupportAgent{ID: b.AgentID, CaseRef: b.CaseRef}
	if err := h.service.SupportLegalHold(c.Request.Context(), c.GetString("service_name"), a, c.Param("threadId"), *b.Hold); err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusOK, gin.H{"legalHold": *b.Hold})
}

func (h *handler) supportLeave(c *gin.Context) {
	var b supportBody
	if err := c.ShouldBindJSON(&b); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body must be JSON with agentId and caseRef.", err))
		return
	}
	if err := h.service.SupportLeave(c.Request.Context(), c.GetString("service_name"), b.agent(), c.Param("threadId")); err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, http.StatusOK, gin.H{"left": true})
}
