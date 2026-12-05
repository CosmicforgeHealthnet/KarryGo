package servicetrust

import (
	"errors"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/adminread"
)

// BridgeCaller is the admin bridge (admin-backoffice-service). Its requests
// carry the signed, delegated Centralized Admin scope in query parameters.
const BridgeCaller = "admin-backoffice-service"

// ErrAdminScope means the delegated scope is missing or does not cover the
// requested pricing resource.
var ErrAdminScope = errors.New("pricing: delegated Admin scope does not authorize this resource")

// AdminScope is the five-part scope the bridge authorized (product implied).
type AdminScope struct {
	Market, Zone, Organization, Tenant string
}

// BridgeScope returns the delegated scope for a bridge request. scoped is
// false for other admin callers (the ops CLI), which are not market-limited.
func BridgeScope(c *gin.Context) (scope AdminScope, scoped bool, err error) {
	if CallerFrom(c) != BridgeCaller {
		return AdminScope{}, false, nil
	}
	scope = AdminScope{Market: c.Query("admin_market"), Zone: c.Query("admin_zone"), Organization: c.Query("admin_organization"), Tenant: c.Query("admin_tenant")}
	if !adminread.Opaque(scope.Market) || !adminread.Opaque(scope.Zone) || !adminread.Opaque(scope.Organization) || !adminread.Opaque(scope.Tenant) {
		return AdminScope{}, true, ErrAdminScope
	}
	return scope, true, nil
}
