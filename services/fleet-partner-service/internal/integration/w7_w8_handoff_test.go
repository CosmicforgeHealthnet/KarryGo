package integration_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	engagementhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/http"
	engagementmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/models"
	engagementrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/repositories"
	engagementusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/usecases"
	financerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/repositories"
	financeusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/noncestore"
)

// TestW7FinanceIngestionProjectsWalletProviderEvents proves Wallet's
// wallet.entry.posted, provider allocation, sub-wallet and withdrawal events
// are projected instead of rejected (60-5).
func TestW7FinanceIngestionProjectsWalletProviderEvents(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Wallet Events", "RC-W7-WALLET")
	service := financeusecases.NewService(financerepos.NewRepository(pool), nil,
		events.NewDomainPublisher(events.NewOutboxRepository(pool)))
	cases := []struct {
		eventType, aggregateType, projection, subject string
		data                                          map[string]any
	}{
		{"wallet.entry.posted.v1", "WALLET_ENTRY", "WALLET_ENTRY", "LEDGER_ACCOUNT",
			map[string]any{"walletEntryId": "fle_1", "ledgerAccountId": "acc_1", "ownerType": "PROVIDER_EARNING", "side": "CREDIT", "amountMinor": 5000, "currency": "NGN"}},
		{"wallet.provider_allocation.posted.v1", "PROVIDER_ALLOCATION", "PROVIDER_ALLOCATION", "PROVIDER_SUBWALLET",
			map[string]any{"allocationId": "pal_1", "providerSubWalletId": "psw_1", "amountMinor": 2500, "currency": "NGN", "status": "POSTED"}},
		{"wallet.provider_subwallet.created.v1", "PROVIDER_SUBWALLET", "PROVIDER_SUBWALLET", "PROVIDER_SUBWALLET",
			map[string]any{"providerSubWalletId": "psw_1", "currency": "NGN", "status": "ACTIVE"}},
		{"wallet.withdrawal.completed.v1", "PROVIDER_WITHDRAWAL", "PROVIDER_WITHDRAWAL", "PROVIDER_SUBWALLET",
			map[string]any{"withdrawalId": "pwd_1", "providerSubWalletId": "psw_1", "amountMinor": 1000, "currency": "NGN", "status": "COMPLETED"}},
	}
	for _, c := range cases {
		wire := events.WireEnvelope{EventID: ids.New("evt"), EventType: c.eventType, SchemaVersion: 1, OccurredAt: time.Now().UTC(),
			Producer: "payment-wallet-service", Aggregate: events.WireAggregate{Type: c.aggregateType, ID: ids.New("agg"), Version: 1},
			OrganizationID: org.ID, CorrelationID: "cor", Data: mustJSON(t, c.data)}
		raw, _ := json.Marshal(wire)
		outcome, err := service.IngestWalletEvent(ctx, raw)
		if err != nil {
			t.Fatalf("%s rejected: %v", c.eventType, err)
		}
		if outcome != "PROCESSED" {
			t.Fatalf("%s outcome %s", c.eventType, outcome)
		}
		var subjectType string
		if err := pool.QueryRow(ctx, `SELECT subject_type FROM fleet_partner_finance_projections WHERE organization_id=$1 AND projection_type=$2 AND wallet_reference=$3`,
			org.ID, c.projection, wire.Aggregate.ID).Scan(&subjectType); err != nil || subjectType != c.subject {
			t.Fatalf("%s projection subject=%q err=%v, want %s", c.eventType, subjectType, err, c.subject)
		}
	}
}

func mustJSON(t *testing.T, v any) json.RawMessage {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

// TestW7PlatformEventIngestAndSupportCallerAllowlist covers the signed
// /platform-events route (inbox dedupe, producer = caller, projection) and
// that /support/events only accepts its allowlisted caller.
func TestW7PlatformEventIngestAndSupportCallerAllowlist(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Platform Events", "RC-W7-PLATFORM")
	gin.SetMode(gin.TestMode)
	sync := synchronization.New(pool, synchronization.Flags{Enabled: true})
	engagementService := engagementusecases.NewService(engagementusecases.Options{Store: engagementrepos.NewRepository(pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Flags: engagementmodels.Flags{Support: true}})
	secrets := serviceauth.Secrets{}
	for _, name := range []string{"driver-hauling-service", "support-dispute-service", "some-other-service"} {
		secrets[name] = []byte(workerOpsCallerSecret)
	}
	router := app.BuildRouter(app.Options{
		Config: config.Config{AppEnv: "test", MaxRequestBodyBytes: 1 << 20}, Metrics: observability.NewMetrics(),
		TokenSigner: auth.NewTokenSigner([]byte("unused-w7-token-secret")),
		Verifier:    serviceauth.NewVerifier(secrets, time.Minute), NonceStore: noncestore.New(pool),
		InternalRoutes: func(group *gin.RouterGroup) {
			synchronization.NewPlatformEventHandler(sync, []string{"driver-hauling-service"}).RegisterInternalRoutes(group)
			engagementhttp.NewInternalHandler(engagementService).WithSupportEventCallers([]string{"support-dispute-service"}).RegisterInternalRoutes(group)
		},
	})
	send := func(caller, path string, body []byte) *httptest.ResponseRecorder {
		recorder := httptest.NewRecorder()
		req := signedInternalRequest(t, http.MethodPost, path, caller, body)
		req.Header.Set("X-Organization-ID", org.ID)
		router.ServeHTTP(recorder, req)
		return recorder
	}
	// X4: the ingest projects only subjects Fleet manages, so the provider
	// must be a member of the organization.
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)
		VALUES($1,$2,'driver-hauling-service','HAULING','prv_1','EXISTING_PROVIDER_LINKED','ACTIVE')`, ids.New("opm"), org.ID); err != nil {
		t.Fatal(err)
	}
	event := events.WireEnvelope{EventID: ids.New("evt"), EventType: "provider.availability.changed", SchemaVersion: 1,
		OccurredAt: time.Now().UTC(), Producer: "driver-hauling-service",
		Aggregate:      events.WireAggregate{Type: "provider", ID: "prv_1", Version: 1},
		OrganizationID: org.ID, CorrelationID: "cor",
		Data: mustJSON(t, map[string]any{"subjectReference": "prv_1", "sourceVersion": 1, "availabilityState": "ONLINE"})}
	body, _ := json.Marshal(event)
	if rec := send("driver-hauling-service", "/internal/fleet-partner/v1/platform-events", body); rec.Code != http.StatusAccepted {
		t.Fatalf("ingest = %d %s", rec.Code, rec.Body.String())
	}
	dup := send("driver-hauling-service", "/internal/fleet-partner/v1/platform-events", body)
	if dup.Code != http.StatusAccepted || !json.Valid(dup.Body.Bytes()) {
		t.Fatalf("duplicate = %d", dup.Code)
	}
	var state string
	if err := pool.QueryRow(ctx, `SELECT safe_state->>'availabilityState' FROM fleet_partner_synchronization_projections
		WHERE organization_id=$1 AND projection_type='provider.availability.changed.v1' AND subject_reference='prv_1'`, org.ID).Scan(&state); err != nil || state != "ONLINE" {
		t.Fatalf("projection state=%q err=%v", state, err)
	}
	if rec := send("some-other-service", "/internal/fleet-partner/v1/platform-events", body); rec.Code != http.StatusForbidden {
		t.Fatalf("foreign caller = %d", rec.Code)
	}
	event.EventID, event.Producer = ids.New("evt"), "driver-dispatch-delivery-service"
	spoofed, _ := json.Marshal(event)
	if rec := send("driver-hauling-service", "/internal/fleet-partner/v1/platform-events", spoofed); rec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("producer != caller = %d", rec.Code)
	}
	support, _ := json.Marshal(map[string]any{"eventId": ids.New("evt"), "caseId": ids.New("case"), "eventType": "status_changed", "status": "open", "sourceVersion": 1})
	if rec := send("some-other-service", "/internal/fleet-partner/v1/support/events", support); rec.Code != http.StatusForbidden {
		t.Fatalf("support event from a non-allowlisted caller = %d", rec.Code)
	}
	if rec := send("support-dispute-service", "/internal/fleet-partner/v1/support/events", support); rec.Code == http.StatusForbidden {
		t.Fatalf("support-dispute-service refused: %s", rec.Body.String())
	}
}

// TestW7EligibilityEventsCarryPlatformReferences proves asset and
// membership events carry the platform identifiers consumers key on.
func TestW7EligibilityEventsCarryPlatformReferences(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Platform Refs", "RC-W7-REFS")
	branch, asset, membership := ids.New("brn"), ids.New("ast"), ids.New("opm")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_branches(id,organization_id,code,name,timezone)VALUES($1,$2,'W7REF','Ref','Africa/Lagos')`, branch, org.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_assets(id,organization_id,branch_id,asset_code,asset_type,ownership_type,platform_vehicle_id)VALUES($1,$2,$3,'W7-REF','TRUCK','COMPANY_OWNED','trk_platform_9')`, asset, org.ID, branch); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-hauling-service','HAULING','prv_77','EXISTING_PROVIDER_LINKED','ACTIVE')`, membership, org.ID); err != nil {
		t.Fatal(err)
	}
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	if err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
		if err := publisher.Publish(ctx, tx, "asset.blocked.v1", "asset", asset, 2, org.ID, "cor", map[string]any{"assetId": asset}); err != nil {
			return err
		}
		return publisher.Publish(ctx, tx, "organization.provider.suspended.v1", "provider_membership", membership, 3, org.ID, "cor", map[string]any{"status": "SUSPENDED"})
	}); err != nil {
		t.Fatal(err)
	}
	var vehicle, category, provider string
	_ = pool.QueryRow(ctx, `SELECT payload->'payload'->>'platformVehicleReference' FROM fleet_partner_outbox WHERE event_type='asset.blocked.v1' AND aggregate_id=$1`, asset).Scan(&vehicle)
	_ = pool.QueryRow(ctx, `SELECT payload->'payload'->>'serviceCategory', payload->'payload'->>'providerId' FROM fleet_partner_outbox WHERE event_type='organization.provider.suspended.v1' AND aggregate_id=$1`, membership).Scan(&category, &provider)
	if vehicle != "trk_platform_9" || category != "HAULING" || provider != "prv_77" {
		t.Fatalf("vehicle=%q category=%q provider=%q", vehicle, category, provider)
	}
}
