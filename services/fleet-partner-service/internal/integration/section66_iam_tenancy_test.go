package integration_test

// Section 66 TEN-001, TEN-002, SEC-002, IAM-001, IAM-002, IAM-003 and IAM-005.
//
// The tenancy and IAM scenarios run the real assets handlers (permission
// gate, request parsing, use case, SQL) behind the production authorizer and
// role bindings stored in PostgreSQL; only the session middleware is a test
// stand-in (rowsRouter). The asset feature is used because it carries a real
// branch_id, writes an audit record and an outbox event on every change, and
// has read, update and command routes, so one fixture exercises every
// tenancy rule.

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	approvalmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/models"
	approvalusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/usecases"
	staffmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/models"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// section66NormalizedError strips the per-request id so two error bodies can
// be compared byte for byte.
func section66NormalizedError(t *testing.T, raw []byte) string {
	t.Helper()
	var envelope map[string]any
	if err := json.Unmarshal(raw, &envelope); err != nil {
		t.Fatalf("decode error body %s: %v", raw, err)
	}
	if body, ok := envelope["error"].(map[string]any); ok {
		delete(body, "requestId")
		delete(body, "request_id")
	}
	out, _ := json.Marshal(envelope)
	return string(out)
}

// section66AssetRow is the persisted state a refused write must not touch.
func section66AssetRow(t *testing.T, f *rows18, id string) string {
	t.Helper()
	var state string
	if err := f.pool.QueryRow(context.Background(), `
		SELECT row_to_json(a)::text FROM fleet_partner_assets a WHERE id = $1`, id).Scan(&state); err != nil {
		t.Fatalf("asset row %s: %v", id, err)
	}
	return state
}

// TestSection66_TEN001_CrossTenantReadIsNotFoundWithoutMetadataLeak: user A
// asks for organization B's asset (and its sub-resources) by id. The answer is
// the same 404 a never-existing id gets, byte for byte apart from the request
// id, so nothing about B's object leaks.
func TestSection66_TEN001_CrossTenantReadIsNotFoundWithoutMetadataLeak(t *testing.T) {
	f := newRows18(t)
	mine := f.asset(t, f.A.Org, f.branchA, "TEN1-A")
	theirs := f.asset(t, f.B.Org, f.branchB, "TEN1-SECRET-B")
	missing := ids.New("ast")

	for _, suffix := range []string{"", "/documents", "/history", "/meter-readings"} {
		foreign := rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/assets/"+theirs.ID+suffix, nil, nil)
		absent := rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/assets/"+missing+suffix, nil, nil)
		if foreign.Status != http.StatusNotFound || absent.Status != http.StatusNotFound {
			t.Fatalf("GET %s: foreign=%d absent=%d, want 404 for both", suffix, foreign.Status, absent.Status)
		}
		if a, b := section66NormalizedError(t, foreign.Raw), strings.ReplaceAll(section66NormalizedError(t, absent.Raw), missing, theirs.ID); a != b {
			t.Fatalf("GET %s: cross-tenant 404 differs from a missing id's 404:\n%s\n%s", suffix, a, b)
		}
		for _, secret := range []string{"TEN1-SECRET-B", f.B.Org, f.branchB} {
			if strings.Contains(string(foreign.Raw), secret) {
				t.Fatalf("GET %s: cross-tenant response leaks %q: %s", suffix, secret, foreign.Raw)
			}
		}
	}
	// The organization's own object is still readable, and its list holds
	// nothing of B's.
	rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/assets/"+mine.ID, nil, nil), 200, "own asset")
	list := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/assets", nil, nil), 200, "own list")
	if strings.Contains(string(list.Raw), theirs.ID) {
		t.Fatalf("A's list contains B's asset: %s", list.Raw)
	}
}

// TestSection66_TEN002_CrossTenantWriteChangesNothing: organization B's owner
// PATCHes and commands organization A's asset. Every call is the safe 404; the
// row is byte-identical afterwards; no audit record and no outbox event is
// written for the asset by B, and nothing at all is written under B for it.
func TestSection66_TEN002_CrossTenantWriteChangesNothing(t *testing.T) {
	f := newRows18(t)
	target := f.asset(t, f.A.Org, f.branchA, "TEN2-A")
	before := section66AssetRow(t, f, target.ID)
	auditsBefore := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1`, target.ID)
	outboxBefore := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1`, target.ID)

	base := "/fleet-partner/v1/assets/" + target.ID
	for _, call := range []struct {
		method, path string
		body         any
	}{
		{"PATCH", base, map[string]any{"expectedVersion": target.Version, "Capacity": 99999, "Make": "hijacked"}},
		{"POST", base + "/archive", map[string]any{"expectedVersion": target.Version}},
		{"POST", base + "/retire", map[string]any{"expectedVersion": target.Version}},
		{"POST", base + "/documents", map[string]any{"MediaFileID": "b-clean", "DocumentType": "ROADWORTHINESS"}},
		{"POST", base + "/reserve", map[string]any{"from": f.now, "to": f.now.Add(time.Hour), "purpose": "MAINTENANCE"}},
	} {
		got := rowsDo(t, f.router, f.B, call.method, call.path, call.body, nil)
		if got.Status != http.StatusNotFound && got.Status != http.StatusForbidden {
			t.Fatalf("%s %s by another organization = %d %s, want 404/403", call.method, call.path, got.Status, got.Raw)
		}
	}
	if after := section66AssetRow(t, f, target.ID); after != before {
		t.Fatalf("cross-tenant writes changed the row:\nbefore %s\nafter  %s", before, after)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1`, target.ID); n != auditsBefore {
		t.Fatalf("audit records for the asset %d -> %d after refused cross-tenant writes", auditsBefore, n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1`, target.ID); n != outboxBefore {
		t.Fatalf("outbox events for the asset %d -> %d after refused cross-tenant writes", outboxBefore, n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND payload::text LIKE '%'||$2||'%'`, f.B.Org, target.ID); n != 0 {
		t.Fatalf("an event under organization B names A's asset (%d rows)", n)
	}
}

// TestSection66_SEC002_IDEnumerationAcrossTenantsLeaksNothing walks every id
// organization B owns, mixed with random ids, through each object route as
// organization A. Every probe gets one identical, content-free 404, so an
// attacker cannot tell "exists elsewhere" from "never existed".
func TestSection66_SEC002_IDEnumerationAcrossTenantsLeaksNothing(t *testing.T) {
	f := newRows18(t)
	var probes []string
	foreign := map[string]bool{}
	for i := 0; i < 4; i++ {
		a := f.asset(t, f.B.Org, f.branchB, "ENUM-B-"+string(rune('A'+i)))
		probes = append(probes, a.ID)
		foreign[a.ID] = true
		probes = append(probes, ids.New("ast"))
	}
	shapes := map[string]map[string]bool{}
	for _, suffix := range []string{"", "/documents", "/history", "/costs", "/meter-readings"} {
		for _, id := range probes {
			got := rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/assets/"+id+suffix, nil, nil)
			if got.Status != http.StatusNotFound {
				t.Fatalf("probe %s%s (foreign=%v) = %d %s, want 404", id, suffix, foreign[id], got.Status, got.Raw)
			}
			normalized := strings.ReplaceAll(section66NormalizedError(t, got.Raw), id, "<id>")
			if shapes[suffix] == nil {
				shapes[suffix] = map[string]bool{}
			}
			shapes[suffix][normalized] = true
		}
		if len(shapes[suffix]) != 1 {
			t.Fatalf("route %q answers foreign and missing ids differently: %v", suffix, shapes[suffix])
		}
	}
	// Enumerating writes is refused the same way and moves nothing.
	for id := range foreign {
		got := rowsDo(t, f.router, f.A, "POST", "/fleet-partner/v1/assets/"+id+"/archive", map[string]any{"expectedVersion": 1}, nil)
		if got.Status != http.StatusNotFound {
			t.Fatalf("archive probe on foreign %s = %d, want 404", id, got.Status)
		}
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_assets WHERE organization_id=$1 AND lifecycle_status<>'ACTIVE'`, f.B.Org); n != 0 {
		t.Fatalf("enumeration changed %d of B's assets", n)
	}
}

// section66CustomRole creates an organization role holding exactly the given
// permissions.
func section66CustomRole(t *testing.T, f *rows18, org string, permissions ...string) string {
	t.Helper()
	role := &staffmodels.Role{Code: "S66-" + strings.ToUpper(ids.New("r")[4:]), Name: "Section 66 exact role", Status: "ACTIVE"}
	if err := staffrepos.NewRoleRepository(f.pool).CreateRole(context.Background(), f.pool, org, role, permissions); err != nil {
		t.Fatalf("create role: %v", err)
	}
	return role.ID
}

// TestSection66_IAM001_ExactPermissionAndBranchScopeSucceedsAndIsAudited: a
// member whose only grant is a custom role holding exactly assets.read and
// assets.manage, bound at branch A, creates and updates an asset in branch A.
// Both succeed and each write leaves its audit record and outbox event.
func TestSection66_IAM001_ExactPermissionAndBranchScopeSucceedsAndIsAudited(t *testing.T) {
	f := newRows18(t)
	role := section66CustomRole(t, f, f.A.Org, "assets.read", "assets.manage")
	member := seedApprovalMember(t, f.pool, f.A.Org, "", "iam001")
	bindRole(t, f.pool, f.A.Org, member, role, staffmodels.ScopeBranch, f.branchA)
	actor := rowsActor{Org: f.A.Org, Member: member}

	created := rowsExpect(t, rowsDo(t, f.router, actor, "POST", "/fleet-partner/v1/assets?branchId="+f.branchA,
		map[string]any{"BranchID": f.branchA, "AssetCode": "IAM1-" + ids.New("x")[4:], "AssetType": "TRUCK"}, nil), 201, "create with exact permission").Object(t)
	id := created["id"].(string)
	updated := rowsExpect(t, rowsDo(t, f.router, actor, "PATCH", "/fleet-partner/v1/assets/"+id+"?branchId="+f.branchA,
		map[string]any{"manufacturer": "Volvo"}, map[string]string{"If-Match": "1"}), 200, "update with exact permission").Object(t)
	if updated["version"] != float64(2) {
		t.Fatalf("update result: %v", updated)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND resource_id=$2 AND actor_id=$3`, f.A.Org, id, member); n != 2 {
		t.Fatalf("audit records by the member for the asset = %d, want 2 (create + update)", n)
	}
	if rowsOutboxCount(t, f.pool, id, "asset.created.v1") != 1 {
		t.Fatal("the create must publish asset.created.v1 once")
	}
}

// TestSection66_IAM002_MissingPermissionIsStable403WithNoWrite: a member of
// the organization whose role lacks assets.manage is refused with 403 and the
// same stable error body on every route, and nothing is written: no asset,
// no audit record, no outbox event.
func TestSection66_IAM002_MissingPermissionIsStable403WithNoWrite(t *testing.T) {
	f := newRows18(t)
	readOnly := section66CustomRole(t, f, f.A.Org, "assets.read")
	member := seedApprovalMember(t, f.pool, f.A.Org, "", "iam002")
	bindRole(t, f.pool, f.A.Org, member, readOnly, staffmodels.ScopeOrganization, "")
	actor := rowsActor{Org: f.A.Org, Member: member}
	existing := f.asset(t, f.A.Org, f.branchA, "IAM2-EXISTING")
	before := section66AssetRow(t, f, existing.ID)
	assetsBefore := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_assets WHERE organization_id=$1`, f.A.Org)
	outboxBefore := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1`, f.A.Org)
	auditsBefore := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND actor_id=$2`, f.A.Org, member)

	codes := map[string]bool{}
	for _, call := range []struct {
		method, path string
		body         any
	}{
		{"POST", "/fleet-partner/v1/assets", map[string]any{"BranchID": f.branchA, "AssetCode": "IAM2-NEW", "AssetType": "TRUCK"}},
		{"PATCH", "/fleet-partner/v1/assets/" + existing.ID, map[string]any{"expectedVersion": existing.Version, "Make": "x"}},
		{"POST", "/fleet-partner/v1/assets/" + existing.ID + "/documents", map[string]any{"MediaFileID": "a-clean", "DocumentType": "ROADWORTHINESS"}},
	} {
		got := rowsExpect(t, rowsDo(t, f.router, actor, call.method, call.path, call.body, nil), http.StatusForbidden, call.method+" "+call.path)
		if got.Error.Code == "" {
			t.Fatalf("403 without an error code: %s", got.Raw)
		}
		codes[got.Error.Code+"|"+got.Error.Message] = true
	}
	if len(codes) != 1 {
		t.Fatalf("permission denials are not one stable error: %v", codes)
	}
	// Reading is still allowed: the 403 comes from the missing permission.
	rowsExpect(t, rowsDo(t, f.router, actor, "GET", "/fleet-partner/v1/assets/"+existing.ID, nil, nil), 200, "read with assets.read")

	if section66AssetRow(t, f, existing.ID) != before {
		t.Fatal("a refused update changed the asset")
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_assets WHERE organization_id=$1`, f.A.Org); n != assetsBefore {
		t.Fatalf("assets %d -> %d after a refused create", assetsBefore, n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1`, f.A.Org); n != outboxBefore {
		t.Fatalf("outbox %d -> %d after refused writes", outboxBefore, n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND actor_id=$2`, f.A.Org, member); n != auditsBefore {
		t.Fatalf("refused writes were audited as changes (%d -> %d)", auditsBefore, n)
	}
}

// TestSection66_IAM003_PermissionInOtherBranchDeniedWithoutLeak: the member
// holds assets.read/manage, but only at branch A. An asset in branch X of the
// same organization is unreadable and unwritable, the refusal is the same
// body a missing id gets, and the asset is untouched.
func TestSection66_IAM003_PermissionInOtherBranchDeniedWithoutLeak(t *testing.T) {
	f := newRows18(t)
	role := section66CustomRole(t, f, f.A.Org, "assets.read", "assets.manage")
	member := seedApprovalMember(t, f.pool, f.A.Org, "", "iam003")
	bindRole(t, f.pool, f.A.Org, member, role, staffmodels.ScopeBranch, f.branchA)
	actor := rowsActor{Org: f.A.Org, Member: member}
	other := f.asset(t, f.A.Org, f.branchX, "IAM3-OTHER-BRANCH-SECRET")
	before := section66AssetRow(t, f, other.ID)
	missing := ids.New("ast")

	for _, query := range []string{"", "?branchId=" + f.branchA} {
		got := rowsDo(t, f.router, actor, "GET", "/fleet-partner/v1/assets/"+other.ID+query, nil, nil)
		absent := rowsDo(t, f.router, actor, "GET", "/fleet-partner/v1/assets/"+missing+query, nil, nil)
		if got.Status != absent.Status || (got.Status != http.StatusNotFound && got.Status != http.StatusForbidden) {
			t.Fatalf("other-branch read%s = %d, missing = %d; want the same 404/403", query, got.Status, absent.Status)
		}
		if section66NormalizedError(t, got.Raw) != strings.ReplaceAll(section66NormalizedError(t, absent.Raw), missing, other.ID) {
			t.Fatalf("other-branch refusal differs from a missing id's: %s vs %s", got.Raw, absent.Raw)
		}
		if strings.Contains(string(got.Raw), "IAM3-OTHER-BRANCH-SECRET") || strings.Contains(string(got.Raw), f.branchX) {
			t.Fatalf("other-branch refusal leaks the asset: %s", got.Raw)
		}
	}
	if got := rowsDo(t, f.router, actor, "PATCH", "/fleet-partner/v1/assets/"+other.ID+"?branchId="+f.branchA,
		map[string]any{"expectedVersion": other.Version, "Make": "x"}, nil); got.Status != http.StatusNotFound && got.Status != http.StatusForbidden {
		t.Fatalf("other-branch update = %d %s", got.Status, got.Raw)
	}
	if section66AssetRow(t, f, other.ID) != before {
		t.Fatal("other-branch write changed the asset")
	}
	list := rowsExpect(t, rowsDo(t, f.router, actor, "GET", "/fleet-partner/v1/assets", nil, nil), 200, "list")
	if strings.Contains(string(list.Raw), other.ID) {
		t.Fatalf("branch-A member's list shows a branch X asset: %s", list.Raw)
	}
}

// TestSection66_IAM005_QuorumRaceDecidesOnceWithOneTerminalEvent: on a quorum
// of two, three approvers decide at the same moment. Exactly two decisions are
// recorded, each by a distinct approver; the request reaches APPROVED once:
// one PENDING->APPROVED history row and one decided event carrying the
// terminal status in the outbox.
func TestSection66_IAM005_QuorumRaceDecidesOnceWithOneTerminalEvent(t *testing.T) {
	f := newApprovalFixture(t, "S66 Quorum Race", "RC-S66-IAM005")
	ctx := context.Background()
	f.activationPolicy(t, f.requester, "S66-QUORUM-2", []approvalmodels.StepSpec{{Quorum: 2}}, nil)
	request := f.request(t, map[string]any{"reason": "s66 race"}, "s66-iam005")

	approvers := []string{
		seedApprovalMember(t, f.pool, f.orgID, "rol_system_admin", "s66race1"),
		seedApprovalMember(t, f.pool, f.orgID, "rol_system_admin", "s66race2"),
		seedApprovalMember(t, f.pool, f.orgID, "rol_system_admin", "s66race3"),
	}
	start := make(chan struct{})
	var wg sync.WaitGroup
	errs := make(chan error, len(approvers))
	for _, approver := range approvers {
		wg.Add(1)
		go func(approver string) {
			defer wg.Done()
			<-start
			_, err := f.service.Decide(ctx, approvalusecases.DecideInput{
				Actor: f.actor(approver), ApprovalRequestID: request.ID,
				Decision: approvalmodels.DecisionApproved, ClientDecisionID: "s66-" + approver,
			})
			errs <- err
		}(approver)
	}
	close(start)
	wg.Wait()
	close(errs)
	won := 0
	for err := range errs {
		if err == nil {
			won++
			continue
		}
		if codeOf(t, err) != errorcodes.ApprovalAlreadyResolved {
			t.Fatalf("losing approver = %v; want approval_already_resolved", err)
		}
	}
	if won != 2 {
		t.Fatalf("successful decisions = %d, want 2", won)
	}
	decisions, err := f.service.Decisions(ctx, f.orgID, request.ID)
	if err != nil || len(decisions) != 2 {
		t.Fatalf("decisions = %d (%v), want 2", len(decisions), err)
	}
	if n := countWhere(t, f.pool, `SELECT count(DISTINCT approver_id) FROM fleet_partner_approval_decisions WHERE approval_request_id=$1`, request.ID); n != 2 {
		t.Fatalf("distinct approvers = %d, want 2", n)
	}
	reloaded, _ := f.service.Get(ctx, f.orgID, request.ID)
	if reloaded.Status != approvalmodels.StatusApproved {
		t.Fatalf("status = %s, want APPROVED", reloaded.Status)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_approval_state_history WHERE approval_request_id=$1 AND to_status='APPROVED'`, request.ID); n != 1 {
		t.Fatalf("APPROVED transitions in history = %d, want 1", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type=$2 AND jsonb_path_exists(payload, '$.**.status ? (@ == "APPROVED")')`, request.ID, approvalusecases.EventApprovalDecided); n != 1 {
		t.Fatalf("terminal (APPROVED) decided events = %d, want 1", n)
	}
}
