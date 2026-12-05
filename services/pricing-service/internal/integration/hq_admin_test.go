package integration

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"cosmicforge/logistics/services/pricing-service/internal/database"
	approvalrepos "cosmicforge/logistics/services/pricing-service/internal/features/approvals/repositories"
	approvalusecases "cosmicforge/logistics/services/pricing-service/internal/features/approvals/usecases"
	geohttp "cosmicforge/logistics/services/pricing-service/internal/features/geography/http"
	georepos "cosmicforge/logistics/services/pricing-service/internal/features/geography/repositories"
	geousecases "cosmicforge/logistics/services/pricing-service/internal/features/geography/usecases"
	policyhttp "cosmicforge/logistics/services/pricing-service/internal/features/policies/http"
	quotehttp "cosmicforge/logistics/services/pricing-service/internal/features/quotes/http"
	rolloutrepos "cosmicforge/logistics/services/pricing-service/internal/features/rollouts/repositories"
	"cosmicforge/logistics/services/pricing-service/internal/platform/audit"
	"cosmicforge/logistics/services/pricing-service/internal/platform/idempotency"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// hqServer is the production admin wiring (policies, geography, quotes) for a
// policyHarness. HQ staff ids used here are never in pricing_operators.
type hqServer struct {
	server *httptest.Server
	h      policyHarness
}

func newHQServer(t *testing.T, h policyHarness, quotes quotehttp.Quotes) hqServer {
	t.Helper()
	geography := geohttp.NewHandler(geousecases.NewService(geousecases.Options{
		Pool:  h.pool,
		Store: func(q database.Querier) geousecases.Store { return georepos.NewStore(q) },
		Approvals: func(q database.Querier) geousecases.Approvals {
			return approvalusecases.NewService(approvalrepos.NewStore(q))
		},
		Operators: h.policies,
		Audit:     audit.NewPostgresRecorder(),
	}))
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{testAdminCaller: []byte(testAdminSecret), testBridgeCaller: []byte(testAdminSecret)}, 5*time.Minute)
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(httpx.RequestID(), httpx.Recovery(), httpx.ErrorHandler())
	policyhttp.RegisterAdminRoutes(router, policyhttp.AdminOptions{
		Handler:      policyhttp.NewHandler(h.policies, approvalusecases.NewService(approvalrepos.NewStore(h.pool)), rolloutrepos.NewStore(h.pool)),
		Verifier:     verifier,
		NonceStore:   h.pool,
		Idempotency:  idempotency.NewStore(h.pool, idempotency.DefaultExpiry),
		AdminCallers: []string{testAdminCaller, testBridgeCaller},
		Extra:        []func(*gin.RouterGroup){geography.Register},
	})
	if quotes != nil {
		quotehttp.RegisterRoutes(router, quotehttp.Options{Handler: quotehttp.NewHandler(quotes), Verifier: verifier, NonceStore: h.pool, QuoteCallers: []string{"driver-taxi-service"}, AdminCallers: []string{testAdminCaller, testBridgeCaller}})
	}
	server := httptest.NewServer(router)
	t.Cleanup(server.Close)
	return hqServer{server: server, h: h}
}

// call signs as caller; a bridge call carries the delegated scope for market.
func (s hqServer) call(t *testing.T, caller, market, method, path string, payload map[string]any) (int, map[string]any) {
	t.Helper()
	var body []byte
	if payload != nil {
		body, _ = json.Marshal(payload)
	}
	target := s.server.URL + "/internal/pricing/v1/admin" + path
	if caller == testBridgeCaller {
		query := url.Values{"admin_market": {market}, "admin_zone": {"zone-1"}, "admin_organization": {"org-1"}, "admin_tenant": {"tenant-1"}}
		separator := "?"
		if bytes.ContainsRune([]byte(path), '?') {
			separator = "&"
		}
		target += separator + query.Encode()
	}
	request, err := http.NewRequest(method, target, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Content-Type", "application/json")
	if method != http.MethodGet {
		request.Header.Set("X-Idempotency-Key", unique("hq-idem"))
	}
	if err := serviceauth.SignRequest(request, caller, []byte(testAdminSecret), body, time.Now()); err != nil {
		t.Fatal(err)
	}
	response, err := s.server.Client().Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	var decoded map[string]any
	_ = json.NewDecoder(response.Body).Decode(&decoded)
	return response.StatusCode, decoded
}

func hqActor(performedBy, approver string, extra map[string]any) map[string]any {
	out := map[string]any{"performed_by": performedBy, "reason": "hq-pricing-change", "hq_approval_id": uuid.NewString(), "hq_approver_ref": approver}
	for k, v := range extra {
		out[k] = v
	}
	return out
}

func data(body map[string]any) map[string]any {
	value, _ := body["data"].(map[string]any)
	return value
}

func TestHQApprovedPolicyLifecycleKeepsFourEyesWithoutOperatorRegister(t *testing.T) {
	h := newPolicyHarness(t)
	where := h.newPlace(t)
	s := newHQServer(t, h, nil)
	ctx := context.Background()
	requester, executor, approver := unique("hq-a"), unique("hq-b"), unique("hq-c")
	seed := seedPayload(t, "taxi_tariff_ng.json")

	// Outside the bridge, a caller who is not a pricing operator is refused.
	status, _ := s.call(t, testAdminCaller, "", http.MethodPost, "/policies/drafts", map[string]any{"performed_by": requester, "reason": "no-hq", "kind": seed["kind"], "geography_level": "MARKET", "geography_ref": where.marketID, "schema_version": seed["schema_version"], "body": seed["body"]})
	if status != http.StatusForbidden {
		t.Fatalf("non-operator draft outside the bridge status = %d, want 403", status)
	}
	// An HQ approval from any caller but the bridge is refused.
	status, _ = s.call(t, testAdminCaller, "", http.MethodPost, "/policies/drafts", hqActor(h.editor, approver, map[string]any{"kind": seed["kind"], "geography_level": "MARKET", "geography_ref": where.marketID, "schema_version": seed["schema_version"], "body": seed["body"]}))
	if status != http.StatusForbidden {
		t.Fatalf("HQ approval from ops CLI status = %d, want 403", status)
	}

	status, body := s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policies/drafts", hqActor(requester, approver, map[string]any{"kind": seed["kind"], "geography_level": "MARKET", "geography_ref": where.marketID, "schema_version": seed["schema_version"], "body": seed["body"]}))
	if status != http.StatusCreated {
		t.Fatalf("HQ draft status = %d: %v", status, body)
	}
	versionID, hash := data(body)["id"].(string), data(body)["body_hash"].(string)
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/submit", hqActor(requester, approver, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("HQ submit status = %d: %v", status, body)
	}
	// The requester cannot be the four-eye approver, even through HQ.
	if status, _ = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/approve", hqActor(executor, requester, map[string]any{"expected_body_hash": hash})); status != http.StatusForbidden {
		t.Fatalf("HQ approval by the requester status = %d, want 403", status)
	}
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/approve", hqActor(executor, approver, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("HQ approve status = %d: %v", status, body)
	}
	var decidedBy string
	if err := h.pool.QueryRow(ctx, `SELECT d.decided_by FROM pricing_approval_decisions d JOIN pricing_approval_requests r ON r.id=d.request_id WHERE r.subject_id=$1`, versionID).Scan(&decidedBy); err != nil || decidedBy != approver {
		t.Fatalf("recorded four-eye approver = %q, %v; want HQ approver %q", decidedBy, err, approver)
	}
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/activate", hqActor(executor, approver, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("HQ activate status = %d: %v", status, body)
	}
	var registered int
	if err := h.pool.QueryRow(ctx, `SELECT count(*) FROM pricing_operators WHERE operator_id IN ($1,$2,$3)`, requester, executor, approver).Scan(&registered); err != nil || registered != 0 {
		t.Fatalf("HQ staff must not need operator rows: %d %v", registered, err)
	}
	var audited int
	if err := h.pool.QueryRow(ctx, `SELECT count(*) FROM pricing_audit_log WHERE subject_id=$1 AND actor_caller=$2 AND performed_by IN ($3,$4)`, versionID, testBridgeCaller, requester, executor).Scan(&audited); err != nil || audited != 4 {
		t.Fatalf("HQ lifecycle audit rows = %d %v; want draft, submit, approve, activate", audited, err)
	}
	var hqRecorded bool
	if err := h.pool.QueryRow(ctx, `SELECT after_snapshot->>'hq_approver_ref'=$2 FROM pricing_audit_log WHERE subject_id=$1 AND action='POLICY_VERSION_APPROVED'`, versionID, approver).Scan(&hqRecorded); err != nil || !hqRecorded {
		t.Fatalf("approval audit does not name the HQ approver: %v", err)
	}
}

// No second approval is required (owner decision 2026-12-05): HQ staff run
// Pricing writes through the bridge directly. Pricing's own four-eye rule stays:
// whoever submitted a version cannot approve it, so a second HQ staff member
// approves it as part of Pricing's own workflow.
func TestHQStaffRunPolicyLifecycleWithoutHQApproval(t *testing.T) {
	h := newPolicyHarness(t)
	where := h.newPlace(t)
	s := newHQServer(t, h, nil)
	ctx := context.Background()
	requester, decider := unique("hq-a"), unique("hq-b")
	seed := seedPayload(t, "taxi_tariff_ng.json")
	plain := func(performedBy string, extra map[string]any) map[string]any {
		out := map[string]any{"performed_by": performedBy, "reason": "hq-direct"}
		for k, v := range extra {
			out[k] = v
		}
		return out
	}
	status, body := s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policies/drafts", plain(requester, map[string]any{"kind": seed["kind"], "geography_level": "MARKET", "geography_ref": where.marketID, "schema_version": seed["schema_version"], "body": seed["body"]}))
	if status != http.StatusCreated {
		t.Fatalf("direct HQ draft status = %d: %v", status, body)
	}
	versionID, hash := data(body)["id"].(string), data(body)["body_hash"].(string)
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/submit", plain(requester, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("direct HQ submit status = %d: %v", status, body)
	}
	if status, _ = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/approve", plain(requester, map[string]any{"expected_body_hash": hash})); status != http.StatusForbidden {
		t.Fatalf("submitter approving their own version status = %d, want 403", status)
	}
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/approve", plain(decider, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("direct HQ approve status = %d: %v", status, body)
	}
	var decidedBy string
	if err := h.pool.QueryRow(ctx, `SELECT d.decided_by FROM pricing_approval_decisions d JOIN pricing_approval_requests r ON r.id=d.request_id WHERE r.subject_id=$1`, versionID).Scan(&decidedBy); err != nil || decidedBy != decider {
		t.Fatalf("recorded approver = %q, %v; want %q", decidedBy, err, decider)
	}
	if status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/policy-versions/"+versionID+"/activate", plain(requester, map[string]any{"expected_body_hash": hash})); status != http.StatusOK {
		t.Fatalf("direct HQ activate status = %d: %v", status, body)
	}
	var registered int
	if err := h.pool.QueryRow(ctx, `SELECT count(*) FROM pricing_operators WHERE operator_id IN ($1,$2)`, requester, decider).Scan(&registered); err != nil || registered != 0 {
		t.Fatalf("HQ staff must not need operator rows: %d %v", registered, err)
	}
}

func TestGeographyChangeLifecycleThroughHQ(t *testing.T) {
	h := newPolicyHarness(t)
	where := h.newPlace(t)
	other := h.newPlace(t)
	s := newHQServer(t, h, nil)
	ctx := context.Background()
	requester, executor, approver := unique("hq-geo-a"), unique("hq-geo-b"), unique("hq-geo-c")
	shape := map[string]any{"type": "CIRCLE", "center_lat_e6": 6455000, "center_lng_e6": 3394000, "radius_m": 3000}

	// Reads are limited to the delegated market.
	if status, body := s.call(t, testBridgeCaller, where.marketID, http.MethodGet, "/geography/markets", nil); status != http.StatusOK || len(data(body)["markets"].([]any)) != 1 {
		t.Fatalf("scoped markets = %d %v", status, body)
	}
	if status, _ := s.call(t, testBridgeCaller, where.marketID, http.MethodGet, "/geography/markets/"+other.marketID+"/zones", nil); status != http.StatusForbidden {
		t.Fatalf("foreign market zones status = %d, want 403", status)
	}
	if status, _ := s.call(t, testBridgeCaller, where.marketID, http.MethodGet, "/geography/countries", nil); status != http.StatusOK {
		t.Fatalf("countries status = %d", status)
	}
	if status, _ := s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/geography/changes", hqActor(requester, approver, map[string]any{"kind": "ZONE_CREATE", "market_id": other.marketID, "payload": map[string]any{"code": "X", "name": "X", "shape": shape}})); status != http.StatusForbidden {
		t.Fatalf("foreign market draft status = %d, want 403", status)
	}

	status, body := s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/geography/changes", hqActor(requester, approver, map[string]any{"kind": "ZONE_CREATE", "market_id": where.marketID, "payload": map[string]any{"code": unique("LEKKI"), "name": "Lekki", "shape": shape}}))
	if status != http.StatusCreated {
		t.Fatalf("draft status = %d: %v", status, body)
	}
	changeID := data(body)["id"].(string)
	step := func(action, performer, hqApprover string, version int64, want int) map[string]any {
		t.Helper()
		status, body := s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/geography/changes/"+changeID+"/"+action, hqActor(performer, hqApprover, map[string]any{"expected_version": version}))
		if status != want {
			t.Fatalf("%s status = %d, want %d: %v", action, status, want, body)
		}
		return data(body)
	}
	step("activate", executor, approver, 1, http.StatusConflict) // a draft cannot be applied
	step("submit", requester, approver, 1, http.StatusOK)
	step("approve", executor, approver, 1, http.StatusConflict) // stale version
	step("approve", executor, requester, 2, http.StatusForbidden)
	step("approve", executor, approver, 2, http.StatusOK)
	applied := step("activate", executor, approver, 3, http.StatusOK)
	if applied["status"] != "APPLIED" || applied["result_ref"] == "" {
		t.Fatalf("applied change = %v", applied)
	}
	zoneID := applied["result_ref"].(string)
	status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodGet, "/geography/zones/"+zoneID+"/versions", nil)
	if status != http.StatusOK || len(data(body)["versions"].([]any)) != 1 {
		t.Fatalf("zone versions = %d %v", status, body)
	}
	step("activate", executor, approver, 4, http.StatusConflict) // applied exactly once

	// Switch the new zone off, through the same lifecycle.
	status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodPost, "/geography/changes", hqActor(requester, approver, map[string]any{"kind": "ZONE_STATUS", "market_id": where.marketID, "payload": map[string]any{"zone_id": zoneID, "status": "INACTIVE"}}))
	if status != http.StatusCreated {
		t.Fatalf("status draft = %d: %v", status, body)
	}
	changeID = data(body)["id"].(string)
	step("submit", requester, approver, 1, http.StatusOK)
	step("approve", executor, approver, 2, http.StatusOK)
	step("activate", executor, approver, 3, http.StatusOK)
	var zoneStatus string
	if err := h.pool.QueryRow(ctx, `SELECT status FROM pricing_zones WHERE id=$1`, zoneID).Scan(&zoneStatus); err != nil || zoneStatus != "INACTIVE" {
		t.Fatalf("zone status = %q %v", zoneStatus, err)
	}
	status, body = s.call(t, testBridgeCaller, where.marketID, http.MethodGet, "/geography/changes/"+changeID, nil)
	if status != http.StatusOK || len(data(body)["events"].([]any)) != 4 {
		t.Fatalf("change detail = %d %v", status, body)
	}

	// What was proposed never changes, and changes are never deleted.
	if _, err := h.pool.Exec(ctx, `UPDATE pricing_geography_changes SET payload='{}'::jsonb, version=version+1 WHERE id=$1`, changeID); err == nil {
		t.Fatal("geography change payload was mutable")
	}
	if _, err := h.pool.Exec(ctx, `DELETE FROM pricing_geography_changes WHERE id=$1`, changeID); err == nil {
		t.Fatal("geography change was deletable")
	}
	if _, err := h.pool.Exec(ctx, `DELETE FROM pricing_geography_change_events WHERE change_id=$1`, changeID); err == nil {
		t.Fatal("geography change events were deletable")
	}
	// Operator-register path still works for the ops CLI.
	status, _ = s.call(t, testAdminCaller, "", http.MethodPost, "/geography/changes", map[string]any{"performed_by": unique("unknown"), "reason": "cli", "kind": "ZONE_STATUS", "market_id": where.marketID, "payload": map[string]any{"zone_id": where.zoneID, "status": "INACTIVE"}})
	if status != http.StatusForbidden {
		t.Fatalf("unknown CLI operator status = %d, want 403", status)
	}
	if status, _ = s.call(t, testAdminCaller, "", http.MethodPost, "/geography/changes", map[string]any{"performed_by": h.editor, "reason": "cli", "kind": "ZONE_STATUS", "market_id": where.marketID, "payload": map[string]any{"zone_id": where.zoneID, "status": "INACTIVE"}}); status != http.StatusCreated {
		t.Fatalf("registered CLI editor draft status = %d", status)
	}
}

func TestQuoteAdminReadsAndShadowSummaryAreMarketScoped(t *testing.T) {
	w := newQuoteWorld(t)
	ctx := context.Background()
	response, err := w.quotes.Issue(ctx, taxiCaller, w.request(unique("admin-read"), "economy"))
	if err != nil || len(response.Quotes) != 1 {
		t.Fatalf("issue: %+v %v", response, err)
	}
	quoteID := response.Quotes[0].ID
	s := newHQServer(t, w.h, w.quotes)
	status, body := s.call(t, testBridgeCaller, w.where.marketID, http.MethodGet, "/quotes", nil)
	if status != http.StatusOK {
		t.Fatalf("list status = %d %v", status, body)
	}
	found := false
	for _, item := range data(body)["quotes"].([]any) {
		row := item.(map[string]any)
		if row["market_id"] != w.where.marketID {
			t.Fatalf("foreign market quote disclosed: %v", row)
		}
		found = found || row["id"] == quoteID
	}
	if !found {
		t.Fatal("issued quote missing from scoped list")
	}
	if status, body = s.call(t, testBridgeCaller, w.where.marketID, http.MethodGet, "/quotes/"+quoteID, nil); status != http.StatusOK || data(body)["result"] == nil {
		t.Fatalf("detail = %d %v", status, body)
	}
	request := data(body)["request"].(map[string]any)
	if _, leaked := request["pickup_lat_e6"]; leaked || request["distance_meters"] == nil {
		t.Fatalf("admin quote request must keep priced inputs and drop the pickup point: %v", request)
	}
	if status, _ = s.call(t, testBridgeCaller, "another-market", http.MethodGet, "/quotes/"+quoteID, nil); status != http.StatusNotFound {
		t.Fatalf("foreign market detail status = %d, want 404", status)
	}
	if status, _ = s.call(t, testBridgeCaller, w.where.marketID, http.MethodGet, "/quotes?market_id=another-market", nil); status != http.StatusForbidden {
		t.Fatalf("foreign market filter status = %d, want 403", status)
	}
	if status, body = s.call(t, testBridgeCaller, w.where.marketID, http.MethodGet, "/shadow/summary?hours=1", nil); status != http.StatusOK || len(data(body)["rows"].([]any)) == 0 {
		t.Fatalf("scoped shadow summary = %d %v", status, body)
	}
	if status, body = s.call(t, testBridgeCaller, "another-market", http.MethodGet, "/shadow/summary?hours=1", nil); status != http.StatusOK || len(data(body)["rows"].([]any)) != 0 {
		t.Fatalf("foreign market shadow summary = %d %v", status, body)
	}
}
