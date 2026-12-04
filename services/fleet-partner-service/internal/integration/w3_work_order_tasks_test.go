package integration_test

import (
	"context"
	"testing"

	maintenancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
)

// TestW3WorkOrderTasksGateCompletion covers spec 57.5 work_order_tasks over
// HTTP: tasks are sequenced, completion requires every task done or skipped
// (skipped needs a note), and a completed work order takes no more tasks.
func TestW3WorkOrderTasksGateCompletion(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	router := section18Router(t, f.pool, f.svc)
	owner := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "w3-wot-owner")
	asset := f.asset(t, "WOT-1")
	wo, e := f.svc.CreateWorkOrder(ctx, f.t, maintenancemodels.WorkOrder{AssetID: asset.ID, SourceType: "MANUAL", SourceReference: "tasks-" + asset.ID, Priority: "LOW", RequiredWork: "Brake service"})
	if e != nil {
		t.Fatal(e)
	}
	base := "/maintenance/work-orders/" + wo.ID + "/tasks"
	code, first := section18Call(t, router, "POST", base, f.org, owner, map[string]any{"description": "Replace pads", "labourMinutes": 30}, 0)
	if code != 201 || num(first["sequenceNo"]) != 1 || first["status"] != "PENDING" {
		t.Fatalf("add task 1 = %d %v", code, first)
	}
	code, second := section18Call(t, router, "POST", base, f.org, owner, map[string]any{"description": "Bleed brakes"}, 0)
	if code != 201 || num(second["sequenceNo"]) != 2 {
		t.Fatalf("add task 2 = %d %v", code, second)
	}
	if code, _ := section18Call(t, router, "POST", base, f.org, owner, map[string]any{"description": ""}, 0); code != 422 {
		t.Fatalf("empty task = %d", code)
	}
	// Section 58.8 (W2): submit, then a different person approves.
	if wo, e = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "", maintenancemodels.WorkAction{ExpectedVersion: wo.Version, Status: "PENDING_APPROVAL"}); e != nil {
		t.Fatal(e)
	}
	approver := f.t
	approver.ActorID, approver.OrganizationUserID = "w3-approver", "w3-approver"
	wo, e = f.svc.UpdateWorkOrder(ctx, approver, wo.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version})
	if e != nil {
		t.Fatal(e)
	}
	// Open tasks block completion.
	if _, e = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); appCode(e) != "work_order_tasks_incomplete" {
		t.Fatalf("complete with open tasks = %v", e)
	}
	if code, out := section18Call(t, router, "POST", base+"/"+first["id"].(string)+"/complete", f.org, owner, map[string]any{"resultNote": "Pads replaced", "labourMinutes": 40}, 0); code != 200 || out["status"] != "DONE" || num(out["labourMinutes"]) != 40 {
		t.Fatalf("complete task 1 = %d %v", code, out)
	}
	if code, _ := section18Call(t, router, "POST", base+"/"+first["id"].(string)+"/complete", f.org, owner, map[string]any{}, 0); code != 409 {
		t.Fatalf("completing a done task again = %d", code)
	}
	if code, _ := section18Call(t, router, "POST", base+"/"+second["id"].(string)+"/complete", f.org, owner, map[string]any{"status": "SKIPPED"}, 0); code != 422 {
		t.Fatalf("skip without note = %d", code)
	}
	if code, _ := section18Call(t, router, "POST", base+"/"+second["id"].(string)+"/complete", f.org, owner, map[string]any{"status": "SKIPPED", "resultNote": "Not needed"}, 0); code != 200 {
		t.Fatalf("skip with note = %d", code)
	}
	if code, list := section18Call(t, router, "GET", base, f.org, owner, nil, 0); code != 200 {
		t.Fatalf("list tasks = %d %v", code, list)
	}
	if wo, e = f.svc.UpdateWorkOrder(ctx, f.t, wo.ID, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: wo.Version}); e != nil || wo.Status != "COMPLETED" {
		t.Fatalf("complete after tasks = %+v %v", wo, e)
	}
	if code, _ := section18Call(t, router, "POST", base, f.org, owner, map[string]any{"description": "Late task"}, 0); code != 409 {
		t.Fatalf("task on completed work order = %d", code)
	}
}
