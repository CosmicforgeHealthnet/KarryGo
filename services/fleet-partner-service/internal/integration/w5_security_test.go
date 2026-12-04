package integration_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	governanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/securityevents"
)

// TestW5SecurityObserverEventsRiskAndAudit covers spec 56 security events,
// session risk and the 64.6 audit minimums at the HTTP layer: a refused
// high-risk request is recorded as a security event and as a DENIED audit
// entry carrying the caller's IP/user-agent hashes; rate-limit denials and
// cross-tenant paths are recorded; a burst of denials raises the session to
// HIGH risk (stored, announced, explainable) and, when enabled, high-risk
// routes then demand step-up; GET /security-events pages the merged store by
// cursor; and the audit chain still verifies with the version 2 hash.
func TestW5SecurityObserverEventsRiskAndAudit(t *testing.T) {
	pool := testPool(t)
	scope, _, _ := section2223Scope(t, pool)
	scope.PermittedBranchIDs = nil
	scope.RequestID = ids.New("req")
	ctx := context.Background()
	org := scope.OrganizationID
	session := ids.New("ses")
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	recorder := securityevents.NewRecorder(pool, publisher)

	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(respond.ErrorHandler())
	router.Use(func(c *gin.Context) {
		c.Set(auth.ClaimsContextKey, auth.Claims{Subject: scope.ActorID, SessionID: session})
		middleware.SetTenant(c, scope)
		c.Next()
	})
	router.Use(middleware.SecurityObserver(middleware.SecurityObserverOptions{Events: recorder, Audit: audit.NewRecorder(), Pool: pool, ContactSecret: []byte("contact-secret")}))
	router.Use(middleware.RequireRiskStepUp(true))
	allow := true
	router.POST("/fleet-partner/v1/roles", func(c *gin.Context) {
		if allow {
			respond.JSON(c, http.StatusOK, gin.H{})
			return
		}
		respond.Error(c, apperrors.Forbidden("no", nil))
	})
	router.GET("/fleet-partner/v1/customers", func(c *gin.Context) { httpx.Abort(c, apperrors.RateLimited("slow down", nil)) })
	router.DELETE("/fleet-partner/v1/organizations/:organizationId/documents/:documentId", func(c *gin.Context) {
		respond.Error(c, apperrors.NotFound("Resource not found.", nil))
	})
	call := func(method, path string) int {
		req := httptest.NewRequest(method, path, nil)
		req.Header.Set("User-Agent", "w5-test-agent")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec.Code
	}
	count := func(eventType string) int {
		var n int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_security_events WHERE organization_id=$1 AND event_type=$2`, org, eventType).Scan(&n)
		return n
	}

	if code := call("POST", "/fleet-partner/v1/roles"); code != http.StatusOK || count(securityevents.TypeAuthorizationDenied) != 0 {
		t.Fatalf("allowed request recorded a denial: %d", code)
	}
	allow = false
	if code := call("POST", "/fleet-partner/v1/roles"); code != http.StatusForbidden {
		t.Fatalf("denied request = %d", code)
	}
	if count(securityevents.TypeAuthorizationDenied) != 1 {
		t.Fatal("authorization denial not recorded")
	}
	var outcome, ipHash, uaHash string
	if err := pool.QueryRow(ctx, `SELECT outcome, COALESCE(ip_hash,''), COALESCE(ua_hash,'') FROM fleet_partner_audit_records WHERE organization_id=$1 AND action='authorization.denied'`, org).Scan(&outcome, &ipHash, &uaHash); err != nil {
		t.Fatal(err)
	}
	if outcome != audit.OutcomeDenied || ipHash == "" || uaHash == "" {
		t.Fatalf("denied audit = %q ip=%q ua=%q", outcome, ipHash, uaHash)
	}
	if code := call("GET", "/fleet-partner/v1/customers"); code != http.StatusTooManyRequests || count(securityevents.TypeRateLimitDenied) != 1 {
		t.Fatalf("rate limit denial not recorded: %d", code)
	}
	if call("DELETE", "/fleet-partner/v1/organizations/"+ids.New("org")+"/documents/doc_1"); count(securityevents.TypeCrossTenantAttempt) != 1 {
		t.Fatal("cross-tenant attempt not recorded")
	}

	// Burst of denials -> HIGH risk, stored once, announced, then step-up.
	for i := 0; i < 4; i++ {
		call("POST", "/fleet-partner/v1/roles")
	}
	allow = true
	if code := call("POST", "/fleet-partner/v1/roles"); code != http.StatusForbidden {
		t.Fatalf("high-risk session not asked for step-up: %d", code)
	}
	var level, reasons string
	if err := pool.QueryRow(ctx, `SELECT risk_level, reasons::text FROM fleet_partner_session_risk_records WHERE session_id=$1 ORDER BY assessed_at DESC LIMIT 1`, session).Scan(&level, &reasons); err != nil {
		t.Fatal(err)
	}
	if level != securityevents.RiskHigh || reasons != `["`+securityevents.RuleDenialBurst+`"]` {
		t.Fatalf("risk record = %s %s", level, reasons)
	}
	call("POST", "/fleet-partner/v1/roles")
	var records, announced int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_session_risk_records WHERE session_id=$1`, session).Scan(&records)
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE event_type='security.risk_detected.v1' AND aggregate_id=$1`, session).Scan(&announced)
	if records != 1 || announced != 1 {
		t.Fatalf("risk deduplication: records %d, events %d", records, announced)
	}
	var membershipStatus string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_organizations WHERE id=$1`, org).Scan(&membershipStatus)
	if membershipStatus == "SUSPENDED" {
		t.Fatal("risk must never suspend")
	}

	// GET /security-events pages the merged store.
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_auth_security_events(id,event_type,severity,organization_id)VALUES($1,'LOGIN_FAILED','WARN',$2)`, ids.New("sec"), org); err != nil {
		t.Fatal(err)
	}
	gov := app.NewGovernanceService(config.Config{SecurityEventsEnabled: true}, pool, publisher, nil)
	seen := map[string]bool{}
	cursor := ""
	for page := 0; page < 20; page++ {
		rows, next, err := gov.SecurityEvents(ctx, scope, governanceusecases.SecurityEventQuery{Limit: 3, Cursor: cursor})
		if err != nil {
			t.Fatal(err)
		}
		for _, r := range rows {
			id := r["id"].(string)
			if seen[id] {
				t.Fatalf("event %s returned twice", id)
			}
			seen[id] = true
		}
		if next == "" {
			break
		}
		cursor = next
	}
	var total int
	_ = pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM fleet_partner_security_events WHERE organization_id=$1)+(SELECT count(*) FROM fleet_partner_auth_security_events WHERE organization_id=$1)`, org).Scan(&total)
	if len(seen) != total {
		t.Fatalf("paged %d events, store has %d", len(seen), total)
	}
	filtered, _, err := gov.SecurityEvents(ctx, scope, governanceusecases.SecurityEventQuery{Source: "AUTHENTICATION"})
	if err != nil || len(filtered) != 1 {
		t.Fatalf("source filter = %d %v", len(filtered), err)
	}
	if _, _, err := gov.SecurityEvents(ctx, scope, governanceusecases.SecurityEventQuery{Severity: "LOUD"}); appCode(err) != "validation_failed" {
		t.Fatalf("bad severity = %v", err)
	}

	// The chain verifies with outcome/ip/ua hashed in (hash_version 2).
	partition, _ := audit.PartitionKey(org, time.Now().UTC().Format("2006-01"))
	result, err := audit.VerifyChain(ctx, pool, partition)
	if err != nil || !result.Valid() || result.EntriesChecked == 0 {
		t.Fatalf("chain = %+v %v", result, err)
	}
	var version int
	_ = pool.QueryRow(ctx, `SELECT max(hash_version) FROM fleet_partner_audit_records WHERE organization_id=$1`, org).Scan(&version)
	if version != 2 {
		t.Fatalf("hash version = %d", version)
	}
}
