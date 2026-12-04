package integration_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	fleetevents "cosmicforge/logistics/services/fleet-partner-service/internal/events"
	approvalmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/models"
	approvalrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/repositories"
	approvalusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/usecases"
	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/approvalgate"
)

// stubApprovalID is the one request id stubApprovals treats as approved.
const stubApprovalID = "apr_stub_approved"

// stubApprovals is an approval port that raises stubApprovalID and approves
// only it; suites that test something other than approval itself use it.
type stubApprovals struct{}

func (stubApprovals) Request(context.Context, approvalgate.RequestInput) (string, error) {
	return stubApprovalID, nil
}
func (stubApprovals) RequireApproved(_ context.Context, _ string, id string, _ map[string]any) error {
	if id != stubApprovalID {
		return errors.New("not approved")
	}
	return nil
}

// TestSection58_AssetMatrixEnforcedByDatabase tries every operational move
// as a raw UPDATE and proves the trigger accepts exactly the Go matrix.
func TestSection58_AssetMatrixEnforcedByDatabase(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	a := f.asset(t, "S58-MATRIX")
	conn, err := f.pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Release()
	for _, from := range assetsmodels.OperationalStatuses() {
		for _, to := range assetsmodels.OperationalStatuses() {
			if from == to {
				continue
			}
			// Place the asset in `from` with triggers off for this session
			// (setup only), then attempt the move with the guard active.
			if _, err := conn.Exec(ctx, `SET session_replication_role = replica`); err != nil {
				t.Fatal(err)
			}
			if _, err := conn.Exec(ctx, `UPDATE fleet_partner_assets SET operational_status=$2 WHERE id=$1`, a.ID, from); err != nil {
				t.Fatal(err)
			}
			if _, err := conn.Exec(ctx, `SET session_replication_role = origin`); err != nil {
				t.Fatal(err)
			}
			_, err := conn.Exec(ctx, `UPDATE fleet_partner_assets SET operational_status=$2 WHERE id=$1`, a.ID, to)
			if want := assetsmodels.CanTransitionOperational(from, to); (err == nil) != want {
				t.Errorf("%s -> %s: db err=%v, matrix allows=%v", from, to, err, want)
			}
		}
	}
	// Lifecycle: ACTIVE -> RETIRED -> ARCHIVED only; never back.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET operational_status='AVAILABLE' WHERE id=$1 AND operational_status<>'AVAILABLE'`, a.ID); err != nil {
		t.Logf("reset: %v", err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET lifecycle_status='RETIRED' WHERE id=$1`, a.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET lifecycle_status='ACTIVE' WHERE id=$1`, a.ID); err == nil {
		t.Fatal("RETIRED -> ACTIVE must be refused")
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET operational_status='BLOCKED' WHERE id=$1`, a.ID); err == nil {
		t.Fatal("a retired asset must not change operational status")
	}
}

// TestSection58_RetiredAssetIsNeverBlocked is the regression for the guard
// that compared lifecycle values against operational_status.
func TestSection58_RetiredAssetIsNeverBlocked(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	f.svc.SetApprovals(stubApprovals{})
	a := f.asset(t, "S58-RETIRED")
	if _, err := f.svc.RetireAsset(ctx, f.t, a.ID, a.Version, stubApprovalID); err != nil {
		t.Fatal(err)
	}
	tx, err := f.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if err := f.svc.BlockAssetForDeclineTx(ctx, tx, f.org, a.ID); err != nil {
		t.Fatalf("decline block on retired asset: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	got, _ := f.svc.GetAsset(ctx, f.t, a.ID)
	if got.OperationalStatus == assetsmodels.OpBlocked || got.State != "retired" {
		t.Fatalf("retired asset = %s/%s state %s", got.OperationalStatus, got.LifecycleStatus, got.State)
	}
}

// TestSection58_AssetRetirementRequiresRealApproval drives retirement
// through the WP9 approval framework: request, refusal of self-approval,
// approval by another admin, then retirement. UpdateAsset can no longer
// retire.
func TestSection58_AssetRetirementRequiresRealApproval(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	seedEligibleOrganization(t, f.pool, f.org)
	approvals := approvalusecases.NewService(approvalusecases.Options{
		Pool: f.pool, Approvals: approvalrepos.NewRepository(f.pool),
		Eligibility: newEligibilityService(f.pool, healthyAuthority("drv-s58", "")),
		Roles:       staffrepos.NewRoleRepository(f.pool), Subjects: approvalrepos.NewSubjectVersions(f.pool),
		Events: fleetevents.NewDomainPublisher(fleetevents.NewOutboxRepository(f.pool)),
	})
	f.svc.SetApprovals(app.NewApprovalGate(approvals))
	requester := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "retire-requester")
	scope := f.t
	scope.OrganizationUserID, scope.ActorID = requester, requester
	a := f.asset(t, "S58-RETIRE-APPROVAL")

	if _, err := f.svc.UpdateAsset(ctx, scope, a.ID, a.Version, assetsmodels.Asset{Capacity: -1, Odometer: -1, OperatingHours: -1}, "RETIRE"); err == nil {
		t.Fatal("UpdateAsset must not retire without approval")
	}
	pending, err := f.svc.RetireAsset(ctx, scope, a.ID, a.Version, "")
	if err != nil || pending.ApprovalRequestID == "" || pending.LifecycleStatus != assetsmodels.LifecycleActive {
		t.Fatalf("retire request = %+v, %v", pending, err)
	}
	if _, err := f.svc.RetireAsset(ctx, scope, a.ID, a.Version, pending.ApprovalRequestID); err == nil {
		t.Fatal("retirement must wait for the approval decision")
	}
	actor := func(member string) approvalusecases.Actor {
		return approvalusecases.Actor{OrganizationID: f.org, OrganizationUserID: member, ActorType: approvalmodels.ActorOrganizationUser, ActorID: member}
	}
	if _, err := approvals.Decide(ctx, approvalusecases.DecideInput{Actor: actor(requester), ApprovalRequestID: pending.ApprovalRequestID, Decision: approvalmodels.DecisionApproved, ClientDecisionID: "self"}); err == nil {
		t.Fatal("the requester must not approve their own retirement")
	}
	approver := seedApprovalMember(t, f.pool, f.org, "rol_system_admin", "retire-approver")
	if _, err := approvals.Decide(ctx, approvalusecases.DecideInput{Actor: actor(approver), ApprovalRequestID: pending.ApprovalRequestID, Decision: approvalmodels.DecisionApproved, ClientDecisionID: "ok"}); err != nil {
		t.Fatalf("approve: %v", err)
	}
	retired, err := f.svc.RetireAsset(ctx, scope, a.ID, a.Version, pending.ApprovalRequestID)
	if err != nil || retired.LifecycleStatus != assetsmodels.LifecycleRetired || retired.State != "retired" {
		t.Fatalf("retire = %+v, %v", retired, err)
	}
	var cited int
	if err := f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND approval_reference=$2`, a.ID, pending.ApprovalRequestID).Scan(&cited); err != nil || cited != 1 {
		t.Fatalf("audit rows citing the approval = %d, %v", cited, err)
	}
}

// TestSection58_AssetReservation covers POST /assets/{id}/reserve semantics:
// immediate and scheduled windows, overlap refusal, bounds, conversion to an
// assignment, and the sweep that starts and expires reservations.
func TestSection58_AssetReservation(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	now := f.now
	a := f.asset(t, "S58-RESERVE")

	if _, err := f.svc.Reserve(ctx, f.t, a.ID, assetsmodels.ReserveInput{From: now, To: now.Add(time.Hour)}); err == nil {
		t.Fatal("purpose is required")
	}
	if _, err := f.svc.Reserve(ctx, f.t, a.ID, assetsmodels.ReserveInput{From: now, To: now.Add(31 * 24 * time.Hour), Purpose: "x"}); err == nil {
		t.Fatal("a reservation longer than 30 days must be refused")
	}
	immediate, err := f.svc.Reserve(ctx, f.t, a.ID, assetsmodels.ReserveInput{From: now, To: now.Add(time.Hour), Purpose: "VIP transfer"})
	if err != nil || immediate.Status != assetsmodels.ReservationActive {
		t.Fatalf("immediate reservation = %+v, %v", immediate, err)
	}
	got, _ := f.svc.GetAsset(ctx, f.t, a.ID)
	if got.OperationalStatus != assetsmodels.OpReserved || got.State != "reserved" {
		t.Fatalf("asset after reserve = %s", got.OperationalStatus)
	}
	if _, err := f.svc.Reserve(ctx, f.t, a.ID, assetsmodels.ReserveInput{From: now.Add(30 * time.Minute), To: now.Add(2 * time.Hour), Purpose: "overlap"}); err == nil {
		t.Fatal("an overlapping reservation must be refused")
	}
	later, err := f.svc.Reserve(ctx, f.t, a.ID, assetsmodels.ReserveInput{From: now.Add(2 * time.Hour), To: now.Add(3 * time.Hour), Purpose: "later run"})
	if err != nil || later.Status != assetsmodels.ReservationScheduled {
		t.Fatalf("scheduled reservation = %+v, %v", later, err)
	}
	var reservedEvents int
	if err := f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type LIKE 'asset.reserved%'`, a.ID).Scan(&reservedEvents); err != nil || reservedEvents != 2 {
		t.Fatalf("asset.reserved events = %d, %v", reservedEvents, err)
	}

	// The sweep after the first window: it expires, the asset is available.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_asset_reservations SET reserved_from=reserved_from-interval '2 hours',reserved_to=reserved_to-interval '2 hours' WHERE id=$1`, immediate.ID); err != nil {
		t.Fatal(err)
	}
	if err := f.svc.RunMaintenance(ctx, f.org); err != nil {
		t.Fatal(err)
	}
	got, _ = f.svc.GetAsset(ctx, f.t, a.ID)
	if got.OperationalStatus != assetsmodels.OpAvailable {
		t.Fatalf("asset after expiry = %s", got.OperationalStatus)
	}
	// The second window starts: the sweep reserves the asset, and assigning
	// it consumes the reservation.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_asset_reservations SET reserved_from=now()-interval '1 minute' WHERE id=$1`, later.ID); err != nil {
		t.Fatal(err)
	}
	if err := f.svc.RunMaintenance(ctx, f.org); err != nil {
		t.Fatal(err)
	}
	got, _ = f.svc.GetAsset(ctx, f.t, a.ID)
	if got.OperationalStatus != assetsmodels.OpReserved {
		t.Fatalf("asset after window start = %s", got.OperationalStatus)
	}
	if _, err := f.svc.Assign(ctx, f.t, a.ID, assetsmodels.Assignment{ProviderMembershipID: f.member, AssignmentType: "PRIMARY", StartAt: f.now}); err != nil {
		t.Fatalf("assign reserved asset: %v", err)
	}
	var status string
	if err := f.pool.QueryRow(ctx, `SELECT status FROM fleet_partner_asset_reservations WHERE id=$1`, later.ID).Scan(&status); err != nil || status != assetsmodels.ReservationConsumed {
		t.Fatalf("reservation after assignment = %s, %v", status, err)
	}
	// A blocked asset cannot be reserved.
	b := f.asset(t, "S58-RESERVE-BLOCKED")
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET operational_status='BLOCKED' WHERE id=$1`, b.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.Reserve(ctx, f.t, b.ID, assetsmodels.ReserveInput{From: now, To: now.Add(time.Hour), Purpose: "x"}); err == nil {
		t.Fatal("a blocked asset must not be reservable")
	}
}

// TestSection58_AssetReserveRoute exercises POST /assets/{id}/reserve over
// HTTP: permission, tenant isolation and success.
func TestSection58_AssetReserveRoute(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	router := section18Router(t, f.pool, f.svc)
	owner := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "reserve-owner")
	none := seedApprovalMember(t, f.pool, f.org, "", "reserve-none")
	a := f.asset(t, "S58-ROUTE")
	body := map[string]any{"from": time.Now().UTC().Format(time.RFC3339), "to": time.Now().UTC().Add(time.Hour).Format(time.RFC3339), "purpose": "audit visit"}
	if code, _ := section18Call(t, router, "POST", "/assets/"+a.ID+"/reserve", f.org, none, body, 0); code != 403 {
		t.Fatalf("reserve without permission = %d", code)
	}
	other := createOrganization(t, f.pool, "S58 Other Co", "RC-S58-OTHER-RES")
	otherOwner := seedApprovalMember(t, f.pool, other.ID, "rol_system_owner", "reserve-other")
	if code, _ := section18Call(t, router, "POST", "/assets/"+a.ID+"/reserve", other.ID, otherOwner, body, 0); code != 404 {
		t.Fatalf("cross-tenant reserve = %d, want 404", code)
	}
	code, data := section18Call(t, router, "POST", "/assets/"+a.ID+"/reserve", f.org, owner, body, 0)
	if code != 201 || data["status"] != assetsmodels.ReservationActive {
		t.Fatalf("reserve = %d %v", code, data)
	}
}
