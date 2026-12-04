package middleware

import (
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/auth"
)

// Section 65.4 request-log context and Section 65.3 security-denial
// classification. Everything here derives from the matched route TEMPLATE
// (never the raw path) plus values gin already resolved, so the metric
// labels stay bounded; identifiers go to the log line only.

// RouteClass names the route class a template belongs to.
func RouteClass(route string) string {
	switch {
	case strings.HasPrefix(route, "/internal/"):
		return "internal"
	case strings.HasPrefix(route, "/fleet-partner/integrations/"):
		return "integration"
	case strings.HasPrefix(route, "/fleet-partner/public/"):
		return "customer_link"
	case strings.HasPrefix(route, "/fleet-partner/v1/auth"):
		return "public_auth"
	case strings.HasPrefix(route, "/fleet-partner/"):
		return "corporate"
	case route == "unmatched":
		return "unmatched"
	default:
		return "platform"
	}
}

// SecurityDenialFamily classifies a denied request into a bounded reason
// family, or "" when the request was not a security denial. The error code
// refines the status: a 403 carrying a step-up code is a step-up denial,
// not a generic authorization one.
func SecurityDenialFamily(route string, status int, errorCode string) string {
	code := strings.ToLower(errorCode)
	switch status {
	case 401:
		if RouteClass(route) == "internal" {
			return "service_auth"
		}
		if strings.Contains(code, "session") {
			return "session"
		}
		return "authentication"
	case 403:
		switch {
		case strings.Contains(code, "step_up"):
			return "step_up"
		case strings.Contains(code, "replay") || strings.Contains(code, "nonce"):
			return "replay"
		case strings.Contains(code, "branch"):
			return "branch_scope"
		case strings.Contains(code, "organization") || strings.Contains(code, "membership") ||
			strings.Contains(code, "tenant") || strings.Contains(code, "scope"):
			return "tenant_scope"
		case RouteClass(route) == "internal":
			return "service_scope"
		}
		return "authorization"
	case 429:
		return "rate_limited"
	}
	return ""
}

// ResourceFromRoute names the resource a request addressed: the last
// path parameter that is an identifier. ":membershipId" gives
// ("membership", <value>); a bare ":id" takes its type from the preceding
// path segment (".../webhooks/:id" gives "webhooks"). A route with no
// identifier parameter returns ("", "").
func ResourceFromRoute(route string, param func(string) string) (string, string) {
	segments := strings.Split(route, "/")
	for i := len(segments) - 1; i >= 0; i-- {
		segment := segments[i]
		if !strings.HasPrefix(segment, ":") {
			continue
		}
		name := segment[1:]
		var resourceType string
		switch {
		case name == "id" && i > 0:
			resourceType = segments[i-1]
		case strings.HasSuffix(name, "Id") && len(name) > 2:
			resourceType = camelToSnake(strings.TrimSuffix(name, "Id"))
		default:
			continue
		}
		value := param(name)
		if value == "" || resourceType == "" {
			return "", ""
		}
		return resourceType, value
	}
	return "", ""
}

func camelToSnake(s string) string {
	var b strings.Builder
	for i, r := range s {
		if r >= 'A' && r <= 'Z' {
			if i > 0 {
				b.WriteByte('_')
			}
			b.WriteRune(r + ('a' - 'A'))
			continue
		}
		b.WriteRune(r)
	}
	return b.String()
}

// anonymousActorType names the caller when neither tenant resolution nor
// service authentication identified one.
func anonymousActorType(c *gin.Context, route string) string {
	if claims, ok := auth.ClaimsFromContext(c); ok && claims.Subject != "" {
		if claims.Role != "" {
			return claims.Role
		}
		return "corporate_user"
	}
	switch RouteClass(route) {
	case "customer_link":
		return "customer_link"
	case "integration":
		return "api_client"
	}
	return "anonymous"
}
