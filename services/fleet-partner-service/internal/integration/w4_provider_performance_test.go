package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// W4 (Section 59): GET /provider-performance lists live, explainable
// performance summaries of the organization's providers, counting marketplace
// and private company work and keeping declines, expiries, cancellations and
// safety-related declines apart.
func TestW4ProviderPerformance_OrganizationSummary(t *testing.T) {
	f := newRows17(t)
	ctx := context.Background()
	member := func(org, branch string) string {
		id := ids.New("mem")
		if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status,home_branch_id)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'ORGANIZATION_SPONSORED','ACTIVE',NULLIF($4,''))`, id, org, "prv-"+id, branch); err != nil {
			t.Fatal(err)
		}
		return id
	}
	private := func(org, branch, membership, status, reason string, extra string) {
		id := ids.New("pas")
		if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_private_assignments(id,organization_id,branch_id,work_origin,route_stop_id,provider_membership_id,provider_id,execution_service,status,response_deadline,decline_reason,created_by,created_at)VALUES($1,$2,$3,'ROUTE_STOP',$1,$4,'prv','DISPATCH',$5,now()+interval '1 hour',$6,$4,$7)`,
			id, org, branch, membership, status, reason, f.now); err != nil {
			t.Fatal(err)
		}
		if extra != "" {
			if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_private_assignments SET `+extra+` WHERE id=$1`, id); err != nil {
				t.Fatal(err)
			}
		}
	}
	memberA := member(f.A.Org, f.branchA)
	memberX := member(f.A.Org, f.branchX)
	never := ids.New("mem")
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,onboarding_source,status)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH','ORGANIZATION_SPONSORED','INVITED')`, never, f.A.Org); err != nil {
		t.Fatal(err)
	}
	foreignBranch := seedBranch(t, f.pool, f.B.Org, "W4 perf B")
	foreign := member(f.B.Org, foreignBranch)

	private(f.A.Org, f.branchA, memberA, "DECLINED", "UNSAFE_VEHICLE", "declined_at=now()")
	private(f.A.Org, f.branchA, memberA, "COMPLETED", "", "accepted_at=now()")
	private(f.A.Org, f.branchA, memberA, "EXPIRED", "", "expired_at=now()")
	private(f.A.Org, f.branchA, memberA, "CANCELLED", "", "cancelled_at=now()")
	private(f.A.Org, f.branchX, memberX, "COMPLETED", "", "accepted_at=now()")
	private(f.B.Org, foreignBranch, foreign, "COMPLETED", "", "accepted_at=now()")
	// Marketplace work declined by memberA for a non-safety reason.
	providerRef := "prv-" + memberA
	projection := seedProjection(t, f.pool, f.A.Org, "req_w4_perf", "ASSIGNMENT_PENDING")
	marketplace := seedAssignment(t, f.pool, f.A.Org, projection.ID, &providermodels.Membership{ID: memberA, ProviderID: &providerRef}, f.now.Add(time.Hour))
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_assignments SET status='DECLINED', declined_at=now(), created_at=$2 WHERE id=$1`, marketplace.ID, f.now); err != nil {
		t.Fatal(err)
	}
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_assignment_responses(id,organization_id,assignment_id,membership_id,response,reason_code,safety_related,client_response_id)VALUES($1,$2,$3,$4,'DECLINED','PROVIDER_BUSY',false,'crid-w4')`, ids.New("asr"), f.A.Org, marketplace.ID, memberA); err != nil {
		t.Fatal(err)
	}

	from := f.now.Add(-time.Hour).Format(time.RFC3339)
	to := f.now.Add(time.Hour).Format(time.RFC3339)
	base := "/fleet-partner/v1/provider-performance?from=" + from + "&to=" + to
	items := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", base, nil, nil), 200, "summary").Items(t)
	got := rowsIDs(items, "membershipId")
	if len(items) != 2 || !got[memberA] || !got[memberX] || got[never] || got[foreign] {
		t.Fatalf("summary members: %v", got)
	}
	var a map[string]any
	for _, it := range items {
		if it["membershipId"] == memberA {
			a = it
		}
	}
	metrics := a["metrics"].(map[string]any)
	response := metrics["providerResponse"].(map[string]any)
	quality := metrics["companyAssignmentQuality"].(map[string]any)
	safety := metrics["safety"].(map[string]any)
	if response["declined"] != float64(2) || response["expired"] != float64(1) || response["accepted"] != float64(1) {
		t.Fatalf("provider response: %v", response)
	}
	if quality["marketplaceAssignmentsOffered"] != float64(1) || quality["privateAssignmentsOffered"] != float64(4) || quality["cancelledByCompanyBeforeResponse"] != float64(1) {
		t.Fatalf("assignment quality: %v", quality)
	}
	if safety["safetyRelatedDeclines"] != float64(1) {
		t.Fatalf("safety declines: %v", safety)
	}
	reasons := metrics["declineReasons"].(map[string]any)
	if reasons["safety"] != float64(1) || reasons["availability"] != float64(1) {
		t.Fatalf("decline reasons: %v", reasons)
	}
	if exp := a["explanation"].(map[string]any); exp["automaticPunishment"] != false || exp["ranking"] != false {
		t.Fatalf("explanation: %v", exp)
	}

	// Filters: branch, provider, and branch scope narrowing.
	if b := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", base+"&branchId="+f.branchX, nil, nil), 200, "branch filter").Items(t); len(b) != 1 || b[0]["membershipId"] != memberX {
		t.Fatalf("branch filter: %v", rowsIDs(b, "membershipId"))
	}
	if p := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", base+"&providerId="+memberA, nil, nil), 200, "provider filter").Items(t); len(p) != 1 || p[0]["membershipId"] != memberA {
		t.Fatalf("provider filter: %v", rowsIDs(p, "membershipId"))
	}
	confined := rowsActor{Org: f.A.Org, Member: f.A.Member, Branch: f.branchA}
	if c := rowsExpect(t, rowsDo(t, f.router, confined, "GET", base, nil, nil), 200, "confined").Items(t); len(c) != 1 || c[0]["membershipId"] != memberA {
		t.Fatalf("branch-confined summary: %v", rowsIDs(c, "membershipId"))
	}
	if c := rowsExpect(t, rowsDo(t, f.router, confined, "GET", base+"&branchId="+f.branchX, nil, nil), 200, "confined other branch").Items(t); len(c) != 0 {
		t.Fatalf("branch-confined caller read another branch: %v", c)
	}

	// Bounded paging.
	first := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", base+"&limit=1", nil, nil), 200, "page 1")
	var envelope struct {
		Meta struct {
			NextCursor string `json:"nextCursor"`
		} `json:"meta"`
	}
	if err := json.Unmarshal(first.Raw, &envelope); err != nil || envelope.Meta.NextCursor == "" {
		t.Fatalf("page 1 cursor: %s", first.Raw)
	}
	second := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", base+"&limit=1&cursor="+envelope.Meta.NextCursor, nil, nil), 200, "page 2").Items(t)
	if len(second) != 1 || second[0]["membershipId"] == first.Items(t)[0]["membershipId"] {
		t.Fatalf("page 2: %v", second)
	}

	// A period with no work counts nothing; invalid periods are refused.
	empty := rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/provider-performance?from=2020-01-01&to=2020-02-01", nil, nil), 200, "empty period").Items(t)
	for _, it := range empty {
		if it["metrics"].(map[string]any)["companyAssignmentQuality"].(map[string]any)["assignmentsOffered"] != float64(0) {
			t.Fatalf("old period counted work: %v", it)
		}
	}
	rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/provider-performance?from=2026-02-01&to=2026-01-01", nil, nil), 422, "reversed period")
	rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/provider-performance?from=2024-01-01&to=2026-01-01", nil, nil), 422, "too long")
	rowsExpect(t, rowsDo(t, f.router, f.A, "GET", "/fleet-partner/v1/provider-performance?from=yesterday", nil, nil), 422, "bad date")
	rowsExpect(t, rowsDo(t, f.router, f.NoPermission, "GET", base, nil, nil), 403, "no permission")
	if b := rowsExpect(t, rowsDo(t, f.router, f.B, "GET", base, nil, nil), 200, "other org").Items(t); len(b) != 1 || b[0]["membershipId"] != foreign {
		t.Fatalf("other organization summary: %v", rowsIDs(b, "membershipId"))
	}
}
