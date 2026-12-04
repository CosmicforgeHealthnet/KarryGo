package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	compliancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	compliancerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/repositories"
	complianceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/usecases"
	privatemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// TestSection66_COMP001_RequirementsMatchJurisdictionServiceAndAssetType: a
// compliance check applies only the requirements whose service,
// jurisdiction and asset-type scopes match the subject's operating context,
// and only a matching blocking requirement restricts the subject.
// Unscoped requirements always apply, and a context that leaves a scope
// unknown cannot rule a scoped requirement out.
func TestSection66_COMP001_RequirementsMatchJurisdictionServiceAndAssetType(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	scope, branch := section1921Scope(t, pool)
	org := scope.OrganizationID
	authority := &recordingAuthority{configured: true}
	c := complianceusecases.NewService(complianceusecases.Options{Pool: pool, Repository: compliancerepos.NewRepository(pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Dispatch: authority, Hauling: authority,
		Flags: compliancemodels.Flags{Compliance: true, Restrictions: true}})
	activate := func(r compliancemodels.Requirement) compliancemodels.Requirement {
		t.Helper()
		r.Name, r.SubjectType, r.RequirementType, r.Severity, r.EffectiveFrom = r.Code, "ASSET", "DOCUMENT", "HIGH", time.Now().Add(-time.Hour)
		created, err := c.CreateRequirement(ctx, scope, r)
		if err != nil {
			t.Fatal(err)
		}
		created, err = c.UpdateRequirement(ctx, scope, created.ID, created.Version, compliancemodels.Requirement{}, "ACTIVATE")
		if err != nil {
			t.Fatal(err)
		}
		return created
	}
	lagosHaulage := activate(compliancemodels.Requirement{Code: "LAGOS_HAULAGE_PERMIT", RequiredDocumentType: "LAGOS_PERMIT",
		ServiceType: "HAULING", JurisdictionReference: "NG-LA", BlocksOperation: true})
	dispatchOnly := activate(compliancemodels.Requirement{Code: "DISPATCH_BIKE_PERMIT", RequiredDocumentType: "BIKE_PERMIT",
		ServiceType: "DISPATCH", BlocksOperation: true})
	trucks := activate(compliancemodels.Requirement{Code: "TRUCK_AXLE_CERT", RequiredDocumentType: "AXLE_CERT", AssetType: "TRUCK"})
	everywhere := activate(compliancemodels.Requirement{Code: "REGISTRATION", RequiredDocumentType: "REGISTRATION"})

	check := func(in compliancemodels.CheckInput) (map[string]bool, compliancemodels.Check) {
		t.Helper()
		in.SubjectType, in.SubjectReference, in.SourceType, in.SourceVersion = "ASSET", ws4Asset(t, pool, org, branch), "MANUAL", 1
		got, err := c.RunCheck(ctx, scope, in)
		if err != nil {
			t.Fatal(err)
		}
		applied := map[string]bool{}
		for _, r := range got.Results {
			applied[r.RequirementID] = true
		}
		return applied, got
	}

	applied, result := check(compliancemodels.CheckInput{ServiceType: "HAULING", JurisdictionReference: "NG-LA", AssetType: "TRUCK"})
	if !applied[lagosHaulage.ID] || applied[dispatchOnly.ID] || !applied[trucks.ID] || !applied[everywhere.ID] || result.RequirementCount != 3 {
		t.Fatalf("Lagos haulage truck applied %v", applied)
	}
	if result.OverallState != compliancemodels.StateRestricted || result.GoverningRequirementID != lagosHaulage.ID || len(result.RestrictionReferences) != 1 {
		t.Fatalf("Lagos haulage truck check = %+v", result)
	}

	applied, result = check(compliancemodels.CheckInput{ServiceType: "HAULING", JurisdictionReference: "NG-AB", AssetType: "VAN"})
	if applied[lagosHaulage.ID] || applied[dispatchOnly.ID] || applied[trucks.ID] || !applied[everywhere.ID] || result.RequirementCount != 1 {
		t.Fatalf("Abuja haulage van applied %v", applied)
	}
	if len(result.RestrictionReferences) != 0 || result.OverallState == compliancemodels.StateRestricted {
		t.Fatalf("a non-matching blocking requirement restricted the subject: %+v", result)
	}

	applied, result = check(compliancemodels.CheckInput{ServiceType: "DISPATCH", JurisdictionReference: "NG-LA"})
	if applied[lagosHaulage.ID] || !applied[dispatchOnly.ID] || !applied[trucks.ID] || !applied[everywhere.ID] {
		t.Fatalf("Lagos dispatch (asset type unknown) applied %v", applied)
	}
	if result.GoverningRequirementID != dispatchOnly.ID || len(result.RestrictionReferences) != 1 {
		t.Fatalf("Lagos dispatch check = %+v", result)
	}

	// With no operating context at all every requirement still applies.
	applied, _ = check(compliancemodels.CheckInput{})
	if len(applied) != 4 {
		t.Fatalf("context-free check applied %d requirements, want all 4", len(applied))
	}
}

// TestSection66_COMP002_VerificationRevocationRestrictsAndWithdrawsWork:
// consuming a provider verification revocation restricts every membership
// that links the provider and withdraws its pending and accepted private
// assignments (the accepted one through a source execution cancellation),
// each flagged for reassignment; another provider's work is untouched and a
// replayed event changes nothing. A vehicle revocation restricts the asset
// that references the vehicle and withdraws its work the same way.
func TestSection66_COMP002_VerificationRevocationRestrictsAndWithdrawsWork(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	org := f.tenant.OrganizationID
	compliance := complianceusecases.NewService(complianceusecases.Options{Pool: f.pool, Repository: compliancerepos.NewRepository(f.pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)), Flags: compliancemodels.Flags{Compliance: true, Restrictions: true}})
	sync := synchronization.New(f.pool, synchronization.Flags{Enabled: true}).
		WithRevocationHandler(app.NewVerificationRevocationAdapter(compliance, f.private))

	revoked, kept, vehicleProvider := "prv_s66rev_"+ids.New("p")[4:12], "prv_s66keep_"+ids.New("p")[4:12], "prv_s66veh_"+ids.New("p")[4:12]
	for _, provider := range []string{revoked, kept, vehicleProvider} {
		if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'EXISTING_PROVIDER_LINKED','ACTIVE')`,
			"mem_"+provider, org, provider); err != nil {
			t.Fatal(err)
		}
	}
	asset := ids.New("ast")
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_assets(id,organization_id,branch_id,asset_code,asset_type,ownership_type,platform_vehicle_id)VALUES($1,$2,$3,$4,'VAN','COMPANY_OWNED',$5)`,
		asset, org, f.branchID, "S66-"+asset[4:12], "veh_"+vehicleProvider); err != nil {
		t.Fatal(err)
	}

	newAssignment := func(provider string) privatemodels.Assignment {
		order := f.confirmedOrder(t, "S66Rev"+ids.New("o")[4:10])
		return f.assign(t, f.readyShipment(t, order).ID, provider)
	}
	pending := newAssignment(revoked)
	accepted := newAssignment(revoked)
	f.accept(t, accepted)
	other := newAssignment(kept)
	vehicleWork := newAssignment(vehicleProvider)

	ingest := func(eventType, eventID string, data map[string]any) string {
		t.Helper()
		aggregate := "provider"
		if eventType == "vehicle.verification.changed" {
			aggregate = "vehicle"
		}
		raw, _ := json.Marshal(events.WireEnvelope{EventID: eventID, EventType: eventType, SchemaVersion: 1, OccurredAt: time.Now().UTC(),
			Producer: "driver-dispatch-delivery-service", Aggregate: events.WireAggregate{Type: aggregate, ID: data["subjectReference"].(string), Version: 1},
			OrganizationID: org, CorrelationID: eventID, Data: mustJSON(t, data)})
		// The memberships are Dispatch riders, so Dispatch reports them (X4:
		// a producer only speaks for its own providers).
		outcome, err := sync.IngestPlatformEvent(ctx, "driver-dispatch-delivery-service", raw)
		if err != nil {
			t.Fatalf("ingest %s: %v", eventType, err)
		}
		return outcome
	}
	status := func(id string) string {
		t.Helper()
		a, err := f.repo.GetAssignment(ctx, nil, org, id)
		if err != nil {
			t.Fatal(err)
		}
		return a.Status
	}
	restricted := func(subjectType, ref string) bool {
		t.Helper()
		v, err := compliance.CheckSubject(ctx, org, subjectType, ref)
		if err != nil {
			t.Fatal(err)
		}
		return !v.Eligible
	}

	providerEvent := ids.New("evt")
	providerData := map[string]any{"subjectReference": revoked, "providerId": revoked, "sourceVersion": 1, "verificationState": "REVOKED", "reasonCode": "DOCUMENT_FRAUD"}
	if outcome := ingest("provider.verification.changed", providerEvent, providerData); outcome != "PROCESSED" {
		t.Fatalf("revocation outcome = %s", outcome)
	}
	if !restricted("PROVIDER", "mem_"+revoked) {
		t.Fatal("the revoked provider's membership is not restricted")
	}
	if restricted("PROVIDER", "mem_"+kept) {
		t.Fatal("another provider was restricted")
	}
	if s := status(pending.ID); s != privatemodels.StatusCancelled {
		t.Fatalf("pending assignment after revocation = %s", s)
	}
	if s := status(accepted.ID); s != privatemodels.StatusCancelled {
		t.Fatalf("accepted assignment after revocation = %s", s)
	}
	var opStatus string
	if err := f.pool.QueryRow(ctx, `SELECT status FROM fleet_partner_private_execution_operations WHERE assignment_id=$1`, accepted.ID).Scan(&opStatus); err != nil || opStatus != "CANCELLATION_PENDING" {
		t.Fatalf("accepted assignment execution = %s err=%v, want a source cancellation", opStatus, err)
	}
	if s := status(other.ID); s != privatemodels.StatusPending {
		t.Fatalf("another provider's assignment = %s", s)
	}
	for _, id := range []string{pending.ID, accepted.ID} {
		if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='private_assignment.reassignment_required.v1'`, id); n != 1 {
			t.Fatalf("reassignment_required events for %s = %d", id, n)
		}
	}
	restrictions := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_restrictions WHERE organization_id=$1 AND subject_reference=$2`, org, "mem_"+revoked)
	if outcome := ingest("provider.verification.changed", providerEvent, providerData); outcome != "DUPLICATE" {
		t.Fatalf("replayed revocation outcome = %s", outcome)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_restrictions WHERE organization_id=$1 AND subject_reference=$2`, org, "mem_"+revoked); n != restrictions || n != 1 {
		t.Fatalf("restrictions after replay = %d (before %d)", n, restrictions)
	}

	if outcome := ingest("vehicle.verification.changed", ids.New("evt"), map[string]any{"subjectReference": "veh_" + vehicleProvider,
		"vehicleId": "veh_" + vehicleProvider, "sourceVersion": 1, "verificationState": "SUSPENDED"}); outcome != "PROCESSED" {
		t.Fatalf("vehicle revocation outcome = %s", outcome)
	}
	if !restricted("ASSET", asset) {
		t.Fatal("the revoked vehicle's asset is not restricted")
	}
	if s := status(vehicleWork.ID); s != privatemodels.StatusCancelled {
		t.Fatalf("assignment on the revoked vehicle = %s", s)
	}

	// A verification that is still valid changes nothing.
	if outcome := ingest("provider.verification.changed", ids.New("evt"), map[string]any{"subjectReference": kept, "providerId": kept,
		"sourceVersion": 1, "verificationState": "VERIFIED"}); outcome != "PROCESSED" {
		t.Fatalf("verified outcome = %s", outcome)
	}
	if restricted("PROVIDER", "mem_"+kept) || status(other.ID) != privatemodels.StatusPending {
		t.Fatal("a still-valid verification restricted the provider or withdrew its work")
	}
}
