package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	compliancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	compliancerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/repositories"
	complianceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/usecases"
	inspectionsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/models"
	maintenancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// s66eCriticalInspection completes a critical failed inspection on a new
// asset and returns the asset, the inspection and the system work order the
// failure raised.
func s66eCriticalInspection(t *testing.T, f *assetLifecycleFixture, code string) (assetsmodels.Asset, inspectionsmodels.Template, inspectionsmodels.Inspection, maintenancemodels.WorkOrder) {
	t.Helper()
	ctx := context.Background()
	asset := f.asset(t, code)
	tpl, err := f.svc.SaveTemplate(ctx, f.t, "", 0, inspectionsmodels.Template{Name: "Safety " + code, ChecklistItems: json.RawMessage(`[{"code":"brakes","required":true,"critical":true}]`), CriticalityRules: json.RawMessage(`{"criticalFailure":"BLOCK_ASSET"}`)})
	if err != nil {
		t.Fatal(err)
	}
	ins, err := f.svc.CreateInspection(ctx, f.t, inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: tpl.ID, InspectorMembershipID: f.member})
	if err != nil {
		t.Fatal(err)
	}
	ins, err = f.svc.CompleteInspection(ctx, f.t, ins.ID, inspectionsmodels.CompleteInspectionInput{ExpectedVersion: ins.Version, Answers: []inspectionsmodels.Answer{{ItemCode: "brakes", Passed: false}}, DefectSummary: json.RawMessage(`[{"code":"brakes"}]`)})
	if err != nil {
		t.Fatal(err)
	}
	var workID string
	if err = f.pool.QueryRow(ctx, `SELECT id FROM fleet_partner_work_orders WHERE organization_id=$1 AND source_type='INSPECTION' AND source_reference=$2`, f.org, ins.ID).Scan(&workID); err != nil {
		t.Fatalf("critical inspection raised no maintenance work order: %v", err)
	}
	wo, err := f.svc.GetWorkOrder(ctx, f.t, workID)
	if err != nil {
		t.Fatal(err)
	}
	return asset, tpl, ins, wo
}

// TestSection66_ASSET002_CriticalInspectionHoldsAndRestrictsAsset: a
// completed critical failed inspection puts the asset on a maintenance hold
// (a CRITICAL system work order it must clear) and a restriction (BLOCKED,
// with an ACTIVE safety block bound to the inspection), and the asset is no
// longer eligible for or assignable to work.
func TestSection66_ASSET002_CriticalInspectionHoldsAndRestrictsAsset(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	asset, _, ins, wo := s66eCriticalInspection(t, f, "S66-A2")

	if ins.OverallResult != inspectionsmodels.ResultCriticalFail {
		t.Fatalf("overall result = %s, want %s", ins.OverallResult, inspectionsmodels.ResultCriticalFail)
	}
	held, err := f.svc.GetAsset(ctx, f.t, asset.ID)
	if err != nil {
		t.Fatal(err)
	}
	if held.OperationalStatus != assetsmodels.OpBlocked || assetsmodels.SpecState(held.OperationalStatus, held.LifecycleStatus) != "restricted" {
		t.Fatalf("asset after critical inspection = %s, want BLOCKED (restricted)", held.OperationalStatus)
	}
	if n := countRows(t, f.pool, `SELECT count(*) FROM fleet_partner_asset_safety_blocks WHERE asset_id=$1 AND source_type='INSPECTION' AND source_reference=$2 AND status='ACTIVE'`, asset.ID, ins.ID); n != 1 {
		t.Fatalf("active inspection safety blocks = %d, want 1", n)
	}
	if wo.AssetID != asset.ID || wo.Priority != "CRITICAL" || wo.Status == "COMPLETED" || wo.Status == "RETURNED_TO_SERVICE" {
		t.Fatalf("maintenance hold work order = %+v", wo)
	}
	if n := countRows(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='asset.blocked.v1'`, asset.ID); n != 1 {
		t.Fatalf("asset.blocked events = %d, want 1", n)
	}
	decision, err := f.svc.Evaluate(ctx, f.org, asset.ID, f.member, "TRUCK", 10, "DISPATCH", f.now)
	if err != nil || decision.Eligible {
		t.Fatalf("held asset eligibility = %+v err=%v", decision, err)
	}
	if _, err = f.svc.Assign(ctx, f.t, asset.ID, assetsmodels.Assignment{ProviderMembershipID: f.member, AssignmentType: "PRIMARY", StartAt: f.now}); err == nil {
		t.Fatal("an asset on a maintenance hold was assigned")
	}
}

// TestSection66_ASSET003_CompletedWorkOrderDoesNotReturnAssetToService:
// completing the repair work order is not a return to service. The asset
// stays BLOCKED after completion, and the return-to-service gate refuses
// while the critical inspection has no passing follow-up; only after a
// passing follow-up does the authorized return to service release it.
func TestSection66_ASSET003_CompletedWorkOrderDoesNotReturnAssetToService(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	asset, tpl, _, wo := s66eCriticalInspection(t, f, "S66-A3")

	// Drive the repair through the real lifecycle: submit, a different
	// person approves, complete with evidence.
	wo, err := f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "PENDING_APPROVAL"})
	if err != nil {
		// A system work order may already be past DRAFT; approve directly.
		wo, _ = f.svc.GetWorkOrder(ctx, f.t, wo.ID)
	}
	if wo.Status == "PENDING_APPROVAL" {
		approver := f.t
		approver.ActorID, approver.OrganizationUserID = "s66-a3-approver", "s66-a3-approver"
		if wo, err = f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); err != nil {
			t.Fatal(err)
		}
	}
	if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, RequiredWork: "Brake line replaced", EvidenceMediaIDs: []string{"org-evidence"}}); err != nil || wo.Status != "COMPLETED" {
		t.Fatalf("complete repair = %+v %v", wo.Status, err)
	}
	if still, _ := f.svc.GetAsset(ctx, f.t, asset.ID); still.OperationalStatus != assetsmodels.OpBlocked {
		t.Fatalf("completing the work order released the asset: %s", still.OperationalStatus)
	}
	// The return-to-service gate does not pass without a passing follow-up.
	if _, err = f.svc.ReturnToService(ctx, f.t, wo.ID, maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Reason: "repaired", EvidenceMediaIDs: []string{"org-evidence"}}); err == nil {
		t.Fatal("return to service passed without a passing follow-up inspection")
	}
	if still, _ := f.svc.GetAsset(ctx, f.t, asset.ID); still.OperationalStatus != assetsmodels.OpBlocked {
		t.Fatalf("a refused return to service released the asset: %s", still.OperationalStatus)
	}
	if n := countRows(t, f.pool, `SELECT count(*) FROM fleet_partner_asset_safety_blocks WHERE asset_id=$1 AND status='ACTIVE'`, asset.ID); n == 0 {
		t.Fatal("the restriction was lifted although the gate did not pass")
	}
	// A passing follow-up lets the authorized release through.
	followup, err := f.svc.CreateInspection(ctx, f.t, inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: tpl.ID, InspectorMembershipID: f.member})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.svc.CompleteInspection(ctx, f.t, followup.ID, inspectionsmodels.CompleteInspectionInput{ExpectedVersion: followup.Version, Answers: []inspectionsmodels.Answer{{ItemCode: "brakes", Passed: true}}, DefectSummary: json.RawMessage(`[]`)}); err != nil {
		t.Fatal(err)
	}
	wo, _ = f.svc.GetWorkOrder(ctx, f.t, wo.ID)
	// Spec 71.7.3: the return-to-service check is independent of the work;
	// the person who completed the work order cannot release the asset.
	if _, err = f.svc.ReturnToService(ctx, f.t, wo.ID, maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Reason: "repaired and re-inspected", EvidenceMediaIDs: []string{"org-evidence"}}); err == nil {
		t.Fatal("the person who completed the work order released the asset")
	}
	releaser := f.t
	releaser.ActorID, releaser.OrganizationUserID = "s66-a3-releaser", "s66-a3-releaser"
	if _, err = f.svc.ReturnToService(ctx, releaser, wo.ID, maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Reason: "repaired and re-inspected", EvidenceMediaIDs: []string{"org-evidence"}}); err != nil {
		t.Fatalf("authorized return to service after a passing follow-up: %v", err)
	}
	if released, _ := f.svc.GetAsset(ctx, f.t, asset.ID); released.OperationalStatus != assetsmodels.OpAvailable {
		t.Fatalf("asset after return to service = %s, want AVAILABLE", released.OperationalStatus)
	}
}

// s66eComplianceGate makes asset eligibility consult compliance restrictions,
// as the production wiring does.
type s66eComplianceGate struct{ c *complianceusecases.Service }

func (g s66eComplianceGate) Restricted(ctx context.Context, org, typ, ref string) (bool, error) {
	v, err := g.c.CheckSubject(ctx, org, typ, ref)
	return !v.Eligible, err
}

// TestSection66_ASSET004_RequiredDocumentExpiryRestrictsOnceAndBlocksAssignment:
// a blocking requirement for a verified asset document is satisfied; the
// document then expires. The expiry workers (the Section 18 asset sweep and
// the Section 19 compliance sweep) record the expiry and apply exactly one
// restriction, repeated sweeps add none, and the asset can no longer be
// assigned.
func TestSection66_ASSET004_RequiredDocumentExpiryRestrictsOnceAndBlocksAssignment(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	pool := f.pool
	ctx := context.Background()
	repo := compliancerepos.NewRepository(pool)
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	authority := restrictionAuthority{}
	c := complianceusecases.NewService(complianceusecases.Options{Pool: pool, Repository: repo, Events: publisher, Dispatch: authority, Hauling: authority, Flags: compliancemodels.Flags{Compliance: true, Restrictions: true, Workers: true}})

	f.svc = newSection18(app.Section18Options{Pool: pool, Events: publisher, Media: sectionMedia{files: map[string]platformclients.FileMetadata{"org-evidence": {FileID: "org-evidence", OwnerID: f.org, UploadState: "COMPLETED", ScanState: "CLEAN"}}}, Restrictions: s66eComplianceGate{c}, Flags: assetsmodels.Flags{Assets: true, Assignments: true, Inspections: true, Maintenance: true, Breakdowns: true, Inventory: true, Fuel: true, Workers: true}, Now: func() time.Time { return f.now }})
	asset := f.asset(t, "S66-A4")
	docID := ids.New("adc")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_asset_documents(id,organization_id,asset_id,media_file_id,document_type,issued_at,expires_at,verification_status)VALUES($1,$2,$3,'org-evidence','ROAD_WORTHINESS',now()-interval '300 days',now()+interval '60 days','VERIFIED')`, docID, f.org, asset.ID); err != nil {
		t.Fatal(err)
	}
	req, err := c.CreateRequirement(ctx, f.t, compliancemodels.Requirement{Code: "ROADWORTHY", Name: "Road worthiness", SubjectType: "ASSET", RequirementType: "EVIDENCE", RequiredDocumentType: "ROAD_WORTHINESS", Severity: "CRITICAL", BlocksOperation: true, EffectiveFrom: time.Now().UTC().Add(-time.Hour)})
	if err != nil {
		t.Fatal(err)
	}
	if req, err = c.UpdateRequirement(ctx, f.t, req.ID, req.Version, compliancemodels.Requirement{}, "ACTIVATE"); err != nil {
		t.Fatal(err)
	}
	status, err := c.Evaluate(ctx, f.t, compliancemodels.EvaluateInput{SubjectType: "ASSET", SubjectReference: asset.ID, RequirementID: req.ID, SourceType: "ASSET_DOCUMENT", SourceReference: docID, SourceVersion: 1})
	if err != nil || status.State != compliancemodels.StateCompliant {
		t.Fatalf("status with a valid document = %+v err=%v", status, err)
	}

	// Time passes: the document (and the expiry the status recorded) lapse.
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_asset_documents SET expires_at=now()-interval '1 minute' WHERE id=$1`, docID); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_compliance_statuses SET expires_at=now()-interval '1 minute' WHERE id=$1`, status.ID); err != nil {
		t.Fatal(err)
	}
	sweep := func() {
		t.Helper()
		if err := f.svc.RunMaintenance(ctx, f.org); err != nil {
			t.Fatal(err)
		}
		// The compliance sweep job's body (handleComplianceSweep).
		if err := repo.SweepStatuses(ctx, f.org); err != nil {
			t.Fatal(err)
		}
		if err := c.RestrictExpiredStatuses(ctx, f.org); err != nil {
			t.Fatal(err)
		}
	}
	sweep()
	sweep()

	var docStatus string
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM fleet_partner_asset_documents WHERE id=$1`, docID).Scan(&docStatus)
	if docStatus != "EXPIRED" {
		t.Fatalf("document after the expiry sweep = %s, want EXPIRED", docStatus)
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_restrictions WHERE organization_id=$1 AND subject_type='ASSET' AND subject_reference=$2`, f.org, asset.ID); n != 1 {
		t.Fatalf("restrictions after two sweeps = %d, want exactly 1", n)
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='restriction.applied.v1'`, f.org); n != 1 {
		t.Fatalf("restriction.applied events = %d, want 1", n)
	}
	var state, restrictionRef string
	_ = pool.QueryRow(ctx, `SELECT state,restriction_reference FROM fleet_partner_compliance_statuses WHERE id=$1`, status.ID).Scan(&state, &restrictionRef)
	if state != compliancemodels.StateRestricted || restrictionRef == "" {
		t.Fatalf("status after expiry = %s ref=%q, want RESTRICTED with its restriction", state, restrictionRef)
	}
	if gate, _ := c.CheckSubject(ctx, f.org, "ASSET", asset.ID); gate.Eligible {
		t.Fatal("the restricted asset is still compliance-eligible")
	}
	if _, err = f.svc.Assign(ctx, f.t, asset.ID, assetsmodels.Assignment{ProviderMembershipID: f.member, AssignmentType: "PRIMARY", StartAt: f.now}); err == nil {
		t.Fatal("an asset whose required document expired was assigned")
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_asset_assignments WHERE asset_id=$1`, asset.ID); n != 0 {
		t.Fatalf("assignments = %d, want 0", n)
	}
}

// TestSection66_MNT001_HighCostWorkOrderCannotStartWithoutApproval: a work
// order estimated at or above the approval threshold cannot be started,
// scheduled or completed before it is approved, and the approval itself
// needs an approved WORK_ORDER_APPROVAL request.
func TestSection66_MNT001_HighCostWorkOrderCannotStartWithoutApproval(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	f.svc.SetWorkOrderApprovals(stubApprovals{}, 100000)
	asset := f.asset(t, "S66-MNT1")
	approver := f.t
	approver.ActorID, approver.OrganizationUserID = "s66-mnt-approver", "s66-mnt-approver"
	cost, ngn := int64(250000), "NGN"
	wo, err := f.svc.CreateWorkOrder(ctx, f.t, maintenancemodels.WorkOrder{AssetID: asset.ID, SourceType: "MANUAL", SourceReference: "s66-mnt1", RequiredWork: "Gearbox overhaul", EstimatedCostMinor: &cost, CostCurrency: &ngn})
	if err != nil {
		t.Fatal(err)
	}
	blockedStart := func(stage string) {
		t.Helper()
		current, _ := f.svc.GetWorkOrder(ctx, f.t, wo.ID)
		for _, to := range []string{"IN_PROGRESS", "SCHEDULED"} {
			if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: current.Version, Status: to}); err == nil {
				t.Fatalf("%s: high-cost work order moved to %s without approval", stage, to)
			}
		}
		if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: current.Version}); err == nil {
			t.Fatalf("%s: high-cost work order completed without approval", stage)
		}
		if after, _ := f.svc.GetWorkOrder(ctx, f.t, wo.ID); after.Status != current.Status || after.StartedAt != nil {
			t.Fatalf("%s: refused start changed the work order: %+v", stage, after)
		}
	}
	blockedStart("draft")
	if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "PENDING_APPROVAL"}); err != nil {
		t.Fatal(err)
	}
	blockedStart("submitted")
	// Approval without an approval request only raises the request.
	pending, err := f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version})
	if err != nil || pending.Status != "PENDING_APPROVAL" || pending.ApprovalRequestID == "" {
		t.Fatalf("approve without request = %+v %v", pending, err)
	}
	blockedStart("approval requested")
	// An unapproved request does not approve it.
	if _, err = f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, ApprovalRequestID: "apr_not_approved"}); err == nil {
		t.Fatal("an unapproved request approved a high-cost work order")
	}
	blockedStart("unapproved request")
	// Only the approved request lets it start.
	if wo, err = f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, ApprovalRequestID: stubApprovalID}); err != nil || wo.Status != "APPROVED" {
		t.Fatalf("approve with approved request = %+v %v", wo, err)
	}
	if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "IN_PROGRESS"}); err != nil || wo.Status != "IN_PROGRESS" || wo.StartedAt == nil {
		t.Fatalf("start after approval = %+v %v", wo, err)
	}
}
