package integration_test

import (
	"context"
	"testing"

	maintenancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
)

// TestSection58_WorkOrderLifecycle covers 58.8: approve only from
// PENDING_APPROVAL, requester never approves, the cost-threshold approval,
// the SCHEDULED / WAITING_PARTS / QUALITY_CHECK moves and history.
func TestSection58_WorkOrderLifecycle(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	f.svc.SetWorkOrderApprovals(stubApprovals{}, 100000)
	asset := f.asset(t, "S58-WO")
	approver := f.t
	approver.ActorID, approver.OrganizationUserID = "wo-approver", "wo-approver"

	cheapCost, ngn := int64(20000), "NGN"
	wo, err := f.svc.CreateWorkOrder(ctx, f.t, maintenancemodels.WorkOrder{AssetID: asset.ID, SourceType: "MANUAL", SourceReference: "s58-cheap", RequiredWork: "Replace bulb", EstimatedCostMinor: &cheapCost, CostCurrency: &ngn})
	if err != nil || wo.RequestedBy != f.t.ActorID {
		t.Fatalf("create = %+v %v", wo, err)
	}
	if _, err := f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); err == nil {
		t.Fatal("approve from DRAFT must be refused")
	}
	if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "PENDING_APPROVAL"}); err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); err == nil {
		t.Fatal("the requester must not approve")
	}
	if wo, err = f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); err != nil || wo.Status != "APPROVED" || wo.ApprovalRequestID != "" {
		t.Fatalf("below-threshold approve = %+v %v", wo, err)
	}
	for _, step := range []string{"SCHEDULED", "IN_PROGRESS", "WAITING_PARTS", "IN_PROGRESS", "QUALITY_CHECK"} {
		if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: step}); err != nil || wo.Status != step {
			t.Fatalf("move to %s = %v %v", step, wo.Status, err)
		}
	}
	if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "CANCELLED"}); err == nil {
		t.Fatal("QUALITY_CHECK -> CANCELLED must be refused")
	}
	if wo, err = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); err != nil || wo.Status != "COMPLETED" {
		t.Fatalf("complete = %v %v", wo.Status, err)
	}
	var history int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_work_order_history WHERE work_order_id=$1`, wo.ID).Scan(&history)
	if history != 8 {
		t.Fatalf("history rows = %d, want 8", history)
	}

	// Above the threshold: a WORK_ORDER_APPROVAL request is raised first.
	bigCost := int64(500000)
	big, err := f.svc.CreateWorkOrder(ctx, f.t, maintenancemodels.WorkOrder{AssetID: asset.ID, SourceType: "MANUAL", SourceReference: "s58-big", RequiredWork: "Engine rebuild", EstimatedCostMinor: &bigCost, CostCurrency: &ngn})
	if err != nil {
		t.Fatal(err)
	}
	big, _ = f.svc.UpdateWorkOrder(ctx, f.t, big.ID, "", maintenancemodels.WorkAction{ExpectedVersion: big.Version, Status: "PENDING_APPROVAL"})
	pending, err := f.svc.UpdateWorkOrder(ctx, approver, big.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: big.Version})
	if err != nil || pending.Status != "PENDING_APPROVAL" || pending.ApprovalRequestID != stubApprovalID {
		t.Fatalf("threshold approve without request = %+v %v", pending, err)
	}
	if _, err := f.svc.UpdateWorkOrder(ctx, approver, big.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: big.Version, ApprovalRequestID: "apr_other"}); err == nil {
		t.Fatal("an unapproved request must not approve a high-cost work order")
	}
	approved, err := f.svc.UpdateWorkOrder(ctx, approver, big.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: big.Version, ApprovalRequestID: stubApprovalID})
	if err != nil || approved.Status != "APPROVED" || approved.ApprovalRequestID != stubApprovalID {
		t.Fatalf("threshold approve = %+v %v", approved, err)
	}
	// A cost without a currency is refused.
	if _, err := f.svc.CreateWorkOrder(ctx, f.t, maintenancemodels.WorkOrder{AssetID: asset.ID, SourceType: "MANUAL", SourceReference: "s58-bad", RequiredWork: "x", EstimatedCostMinor: &cheapCost}); err == nil {
		t.Fatal("cost without currency must be refused")
	}
}
