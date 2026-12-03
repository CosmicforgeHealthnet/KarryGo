package integration_test

import (
	"context"
	"encoding/json"
	"testing"

	inspectionsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/models"
)

// W4 (Section 59): POST /inspections/{id}/items records checklist results and
// evidence incrementally while an inspection is open; completion evaluates
// the recorded items together with any answers in its own body.
func TestW4InspectionItems_RecordIncrementallyThenComplete(t *testing.T) {
	f := newRows18(t)
	ctx := context.Background()
	checklist := json.RawMessage(`[{"code":"lights","required":true},{"code":"brakes","required":true,"evidenceRequired":true,"critical":true},{"code":"tyres","required":true}]`)
	rules := json.RawMessage(`{"criticalFailure":"BLOCK_ASSET"}`)
	tpl, err := f.svc.SaveTemplate(ctx, f.tenantA(), "", 0, inspectionsmodels.Template{Name: "Daily", AssetTypes: []string{"TRUCK"}, ChecklistItems: checklist, CriticalityRules: rules})
	if err != nil {
		t.Fatal(err)
	}
	inspector := f.membership(t, f.A.Org)
	asset := f.asset(t, f.A.Org, f.branchA, "W4-INS-1")
	ins, err := f.svc.CreateInspection(ctx, f.tenantA(), inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: tpl.ID, InspectorMembershipID: inspector})
	if err != nil {
		t.Fatal(err)
	}
	path := "/fleet-partner/v1/inspections/" + ins.ID + "/items"

	// Validation: unknown code, duplicate code, missing passed, empty list.
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{}}, nil), 422, "empty")
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "wipers", "passed": true}}}, nil), 422, "unknown code")
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{
		map[string]any{"itemCode": "lights", "passed": true}, map[string]any{"itemCode": "lights", "passed": false}}}, nil), 422, "duplicate code")
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights"}}}, nil), 422, "passed missing")
	// Evidence that Media does not hold as clean and owned is refused.
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "brakes", "passed": true, "evidenceMediaIds": []string{"a-quarantine"}}}}, nil), 403, "quarantined evidence")
	// Permission, tenant isolation, branch isolation.
	rowsExpect(t, rowsDo(t, f.router, f.NoPermission, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights", "passed": true}}}, nil), 403, "no permission")
	rowsExpect(t, rowsDo(t, f.router, f.B, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights", "passed": true}}}, nil), 404, "cross tenant")
	confined := rowsActor{Org: f.A.Org, Member: f.A.Member, Branch: f.branchX}
	rowsExpect(t, rowsDo(t, f.router, confined, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights", "passed": true}}}, nil), 404, "other branch")

	// First record: lights failed.
	first := rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights", "passed": false, "note": "left lamp out"}}}, nil), 201, "record lights").Object(t)
	inspection := first["inspection"].(map[string]any)
	if inspection["version"] != float64(ins.Version+1) || len(first["items"].([]any)) != 1 {
		t.Fatalf("first record: %v", first)
	}
	// Upsert: the lamp was replaced, lights now pass; brakes recorded with evidence.
	second := rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"expectedVersion": ins.Version + 1, "items": []any{
		map[string]any{"itemCode": "lights", "passed": true},
		map[string]any{"itemCode": "brakes", "passed": true, "evidenceMediaIds": []string{"a-clean"}}}}, nil), 201, "record second").Object(t)
	items := second["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("recorded items: %v", items)
	}
	for _, raw := range items {
		it := raw.(map[string]any)
		if it["itemCode"] == "lights" && (it["passed"] != true || it["version"] != float64(2)) {
			t.Fatalf("lights not upserted: %v", it)
		}
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_inspection_item_records WHERE inspection_id=$1`, ins.ID); n != 2 {
		t.Fatalf("item rows = %d, want one per item code", n)
	}
	if n := rowsOutboxCount(t, f.pool, ins.ID, "inspection.item_recorded.v1"); n != 2 {
		t.Fatalf("item_recorded events = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action='inspection.item_recorded'`, ins.ID); n != 2 {
		t.Fatalf("item_recorded audit = %d", n)
	}
	// A stale expected version is refused.
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"expectedVersion": ins.Version, "items": []any{map[string]any{"itemCode": "tyres", "passed": true}}}, nil), 409, "stale version")

	// Completion against the version before the last record is refused: the
	// recorded set changed after it was read.
	currentVersion := int64(second["inspection"].(map[string]any)["version"].(float64))
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", "/fleet-partner/v1/inspections/"+ins.ID+"/complete",
		map[string]any{"expectedVersion": currentVersion - 1, "answers": []any{map[string]any{"itemCode": "tyres", "passed": true}}}, nil), 409, "stale completion")
	// Completion without tyres anywhere is refused (mandatory item missing).
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", "/fleet-partner/v1/inspections/"+ins.ID+"/complete",
		map[string]any{"expectedVersion": currentVersion}, nil), 400, "mandatory missing")
	// Completion uses recorded lights + brakes and the tyres answer in its body.
	done := rowsExpect(t, rowsDo(t, f.router, f.A, "POST", "/fleet-partner/v1/inspections/"+ins.ID+"/complete",
		map[string]any{"expectedVersion": currentVersion, "answers": []any{map[string]any{"itemCode": "tyres", "passed": true, "advisory": true}}}, nil), 200, "complete").Object(t)
	if done["status"] != "COMPLETED" || done["overallResult"] != "PASS_WITH_ADVISORY" {
		t.Fatalf("completion: %v", done)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_inspection_results WHERE inspection_id=$1`, ins.ID); n != 3 {
		t.Fatalf("immutable results = %d, want recorded + body items", n)
	}

	// After completion recording is refused, through the API and in the database.
	rowsExpect(t, rowsDo(t, f.router, f.A, "POST", path, map[string]any{"items": []any{map[string]any{"itemCode": "lights", "passed": false}}}, nil), 409, "after completion")
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_inspection_item_records SET passed=false WHERE inspection_id=$1`, ins.ID); err == nil {
		t.Fatal("database allowed a recorded item to change after completion")
	}
}

// A recorded failing critical item is honoured at completion even when the
// completion body does not mention it.
func TestW4InspectionItems_RecordedCriticalFailureBlocksAsset(t *testing.T) {
	f := newRows18(t)
	ctx := context.Background()
	checklist := json.RawMessage(`[{"code":"brakes","required":true,"critical":true}]`)
	tpl, err := f.svc.SaveTemplate(ctx, f.tenantA(), "", 0, inspectionsmodels.Template{Name: "Brakes", ChecklistItems: checklist, CriticalityRules: json.RawMessage(`{"criticalFailure":"BLOCK_ASSET"}`)})
	if err != nil {
		t.Fatal(err)
	}
	asset := f.asset(t, f.A.Org, f.branchA, "W4-INS-2")
	ins, err := f.svc.CreateInspection(ctx, f.tenantA(), inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: tpl.ID, InspectorMembershipID: f.membership(t, f.A.Org)})
	if err != nil {
		t.Fatal(err)
	}
	failed := false
	res, err := f.svc.RecordItems(ctx, f.tenantA(), ins.ID, inspectionsmodels.RecordItemsInput{Items: []inspectionsmodels.ItemInput{{ItemCode: "brakes", Passed: &failed}}})
	if err != nil {
		t.Fatal(err)
	}
	done, err := f.svc.CompleteInspection(ctx, f.tenantA(), ins.ID, inspectionsmodels.CompleteInspectionInput{ExpectedVersion: res.Inspection.Version})
	if err != nil {
		t.Fatal(err)
	}
	if done.OverallResult != inspectionsmodels.ResultCriticalFail {
		t.Fatalf("overall result = %s, want CRITICAL_FAIL from the recorded item", done.OverallResult)
	}
}
