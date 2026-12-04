package middleware

import (
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/contact"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ratelimit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/riskregistry"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/securityevents"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
)

// sessionRiskKey holds the request's securityevents.Assessment.
const sessionRiskKey = "fleet_partner_session_risk"

// SecurityObserverOptions configures SecurityObserver.
type SecurityObserverOptions struct {
	Events *securityevents.Recorder
	Audit  *audit.Recorder
	// Pool is where denied-attempt audit entries are written.
	Pool *pgxpool.Pool
	// ContactSecret keys the IP and user-agent hashes; without it no network
	// hashes are recorded.
	ContactSecret []byte
}

// SecurityObserver runs right after ResolveTenant on tenant routes (spec
// 56 and 64.6). Before the request it stamps the session id and the keyed
// IP/user-agent hashes onto the tenant context (so every audit entry written
// for the request carries them), flags a request that names another
// organization in its path, and assesses session risk for high-risk routes.
// After the request it records what the inner layers refused: a 429 as a
// rate-limit denial, a failed step-up proof, and any 403 on a sensitive or
// high-risk route as an authorization denial (high-risk denials are also
// written to the audit log with outcome DENIED).
//
// Recording never changes the response: a failure to write is swallowed so
// observation cannot turn into a denial of service.
func SecurityObserver(o SecurityObserverOptions) gin.HandlerFunc {
	return func(c *gin.Context) {
		t, ok := TenantFromGin(c)
		if !ok || o.Events == nil {
			c.Next()
			return
		}
		if claims, ok := auth.ClaimsFromContext(c); ok {
			t.SessionID = claims.SessionID
		}
		if len(o.ContactSecret) > 0 {
			t.IPHash = contact.Hash(o.ContactSecret, c.ClientIP())
			t.UAHash = contact.Hash(o.ContactSecret, c.Request.UserAgent())
		}
		SetTenant(c, t)

		route := c.FullPath()
		class, _ := riskregistry.Lookup(c.Request.Method, route)
		base := securityevents.Event{OrganizationID: t.OrganizationID, ActorType: string(t.ActorType), ActorID: t.ActorID,
			SessionID: t.SessionID, RequestID: t.RequestID, IPHash: t.IPHash, UAHash: t.UAHash}
		ctx := c.Request.Context()

		if strings.Contains(route, ":organizationId") {
			if named := c.Param("organizationId"); named != "" && named != t.OrganizationID {
				e := base
				e.EventType, e.Severity = securityevents.TypeCrossTenantAttempt, securityevents.SeverityCritical
				e.Details = map[string]any{"route": route, "method": c.Request.Method}
				_ = o.Events.Record(ctx, nil, e)
			}
		}
		if class == ratelimit.RiskHighRisk {
			if assessment, err := o.Events.Assess(ctx, securityevents.RiskInput{
				OrganizationID: t.OrganizationID, SessionID: t.SessionID, ActorID: t.ActorID,
				Route: c.Request.Method + " " + route, RequestID: t.RequestID, CorrelationID: t.CorrelationID,
				IPHash: t.IPHash, UAHash: t.UAHash, HighRiskAction: true,
			}); err == nil {
				c.Set(sessionRiskKey, assessment)
			}
		}

		c.Next()

		status, code := outcomeOf(c)
		var e securityevents.Event
		switch {
		case status == 429:
			e = base
			e.EventType, e.Severity = securityevents.TypeRateLimitDenied, securityevents.SeverityWarn
		case status == 403 && strings.HasPrefix(code, "step_up_"):
			// A step-up demand without a proof attempt is the normal flow,
			// not a failure; a presented proof that was refused is.
			if strings.TrimSpace(c.GetHeader(stepup.HeaderReference)) == "" {
				return
			}
			e = base
			e.EventType, e.Severity = securityevents.TypeStepUpFailed, securityevents.SeverityWarn
		case status == 403 && (class == ratelimit.RiskHighRisk || class == ratelimit.RiskSensitive):
			e = base
			e.EventType, e.Severity = securityevents.TypeAuthorizationDenied, securityevents.SeverityWarn
		default:
			return
		}
		e.Details = map[string]any{"route": route, "method": c.Request.Method, "code": code, "riskClass": class}
		ctx = c.Request.Context()
		_ = o.Events.Record(ctx, nil, e)
		if e.EventType == securityevents.TypeAuthorizationDenied && class == ratelimit.RiskHighRisk && o.Audit != nil && o.Pool != nil {
			entry := audit.EntryFromTenant(t, "authorization.denied", "route", c.Request.Method+" "+route)
			entry.Outcome = audit.OutcomeDenied
			entry.Reason = code
			entry.NewValues = map[string]any{"code": code, "path": c.Request.URL.Path}
			_ = o.Audit.Record(ctx, o.Pool, entry)
		}
	}
}

// outcomeOf reports the request's final status and error code. An error
// attached with httpx.Abort is rendered by respond.ErrorHandler only after
// this middleware returns, so it is read from c.Errors here.
func outcomeOf(c *gin.Context) (int, string) {
	if len(c.Errors) > 0 && !c.Writer.Written() {
		appErr := apperrors.From(c.Errors.Last().Err)
		return appErr.Status, string(appErr.Code)
	}
	return c.Writer.Status(), c.GetString(respond.ErrorCodeContextKey)
}

// RequireRiskStepUp makes a session the risk rules rated HIGH prove step-up
// (action class security.session_risk) before a high-risk route runs. It is
// mounted after RequireStepUp, which installs the request's proof. Disabled,
// it does nothing: the risk is still recorded and announced.
func RequireRiskStepUp(enabled bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		if !enabled {
			c.Next()
			return
		}
		value, ok := c.Get(sessionRiskKey)
		if assessment, isAssessment := value.(securityevents.Assessment); ok && isAssessment && assessment.Level == securityevents.RiskHigh {
			if err := stepup.Require(c.Request.Context(), stepup.ActionSessionRisk); err != nil {
				httpx.Abort(c, err)
				return
			}
		}
		c.Next()
	}
}
