package integration_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	providershttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/http"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// x1SelfRouter mounts the provider self-availability routes the way the
// internal surface does, with the verified HMAC caller already resolved.
func x1SelfRouter(f *rows10Fixture, caller string) http.Handler {
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(respond.ErrorHandler())
	engine.Use(func(c *gin.Context) {
		c.Set(middleware.ServiceCallerKey, caller)
		c.Next()
	})
	resolver := providershttp.NewSelfResolver(f.service, []string{caller})
	providershttp.RegisterSelfAvailabilityRoutes(engine.Group("/internal/fleet-partner/v1"),
		providershttp.NewSelfAvailabilityHandler(f.service, resolver))
	return engine
}

// TestX1_ProviderSelfTemporaryUnavailability (Section 58.2): the provider,
// through their owning service, marks themselves TEMPORARILY_UNAVAILABLE and
// available again. The move uses the company routes' transition (history,
// audit, outbox), records the provider as the actor, cannot clear an
// unavailability the company set, and another provider service cannot act
// for them.
func TestX1_ProviderSelfTemporaryUnavailability(t *testing.T) {
	f := newRows10Fixture(t)
	ctx := context.Background()
	membership := f.createProvider(t, "x1.self@example.com", "+2348031159101")
	if err := f.service.RecordAssociationOutcome(ctx, f.org, membership, true, "corr-x1-self"); err != nil {
		t.Fatal(err)
	}
	var providerService, providerID string
	if err := f.pool.QueryRow(ctx, `SELECT provider_service, provider_id FROM fleet_partner_organization_provider_memberships WHERE id=$1`, membership).Scan(&providerService, &providerID); err != nil {
		t.Fatal(err)
	}
	router := x1SelfRouter(f, providerService)
	path := "/internal/fleet-partner/v1/providers/" + providerID

	if code, _ := rowsCall(t, router, "POST", path+"/unavailable", map[string]any{"reason": " "}, nil); code != http.StatusBadRequest {
		t.Fatalf("self unavailable without reason = %d, want 400", code)
	}
	until := time.Now().UTC().Add(2 * time.Hour)
	code, body := rowsCall(t, router, "POST", path+"/unavailable", map[string]any{"reason": "flat tyre", "until": until}, nil)
	if code != http.StatusOK || f.membershipStatus(t, membership) != providermodels.StatusTemporarilyUnavailable {
		t.Fatalf("self unavailable = %d %v", code, body)
	}
	var setBy string
	_ = f.pool.QueryRow(ctx, `SELECT unavailable_set_by FROM fleet_partner_organization_provider_memberships WHERE id=$1`, membership).Scan(&setBy)
	if setBy != "platform_service:provider:"+providerID {
		t.Fatalf("unavailable_set_by = %q", setBy)
	}
	// Same transition path as the company route: history, audit, outbox.
	var history, audits, events int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_provider_membership_history WHERE membership_id=$1 AND to_status='TEMPORARILY_UNAVAILABLE' AND actor_id=$2`, membership, "provider:"+providerID).Scan(&history)
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action='provider.status_changed' AND actor_id=$2`, membership, "provider:"+providerID).Scan(&audits)
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type LIKE '%unavailable%'`, membership).Scan(&events)
	if history != 1 || audits != 1 || events < 1 {
		t.Fatalf("history=%d audits=%d events=%d", history, audits, events)
	}

	// Another provider service cannot speak for this provider.
	other := "driver-taxi-service"
	if providerService == other {
		other = "driver-dispatch-delivery-service"
	}
	if code, _ := rowsCall(t, x1SelfRouter(f, other), "POST", path+"/available", nil, nil); code == http.StatusOK {
		t.Fatal("a different provider service must not change this membership")
	}

	// Back to available, by the provider.
	if code, _ := rowsCall(t, router, "POST", path+"/available", nil, nil); code != http.StatusOK || f.membershipStatus(t, membership) != providermodels.StatusActive {
		t.Fatalf("self available = %d status %s", code, f.membershipStatus(t, membership))
	}
	if code, _ := rowsCall(t, router, "POST", path+"/available", nil, nil); code != http.StatusConflict {
		t.Fatalf("self available while ACTIVE = %d, want 409", code)
	}

	// A company-set unavailability is not the provider's to clear.
	if err := f.service.SetTemporarilyUnavailable(ctx, tenant.Context{OrganizationID: f.org, OrganizationUserID: f.owner, ActorType: tenant.ActorTypeOrganizationUser, ActorID: f.owner}, membership, "disciplinary review", nil, 0); err != nil {
		t.Fatal(err)
	}
	if code, _ := rowsCall(t, router, "POST", path+"/available", nil, nil); code != http.StatusConflict {
		t.Fatalf("provider clearing a company-set unavailability = %d, want 409", code)
	}
	if f.membershipStatus(t, membership) != providermodels.StatusTemporarilyUnavailable {
		t.Fatal("company-set unavailability must stay")
	}
}
