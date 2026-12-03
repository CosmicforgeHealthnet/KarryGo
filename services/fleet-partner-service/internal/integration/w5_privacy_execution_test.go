package integration_test

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	exportsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/repositories"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	governancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	governanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/securityevents"
)

// w5FieldKey installs a process field-encryption key for the test.
func w5FieldKey(t *testing.T) *fieldcrypto.Envelope {
	t.Helper()
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	e, err := fieldcrypto.Configure("w5test", []byte("w5test:"+base64.StdEncoding.EncodeToString(key)))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { fieldcrypto.SetDefault(nil) })
	return e
}

// TestW5PrivacyRequestsExecute covers spec 56 privacy execution end to end:
// an approved EXPORT queues a short-lived PRIVACY_SUBJECT export holding the
// subject's organization-held data (restricted notes decrypted), an approved
// ERASURE anonymizes personal fields but keeps safety evidence and writes its
// completion report itself, a legal hold placed after approval blocks the
// erasure at execution, an active relationship fails it with an event, and
// restricted notes are sealed at rest and every read is audited.
func TestW5PrivacyRequestsExecute(t *testing.T) {
	pool := testPool(t)
	w5FieldKey(t)
	scope, _, _ := section2223Scope(t, pool)
	scope.PermittedBranchIDs = nil
	ctx := context.Background()
	org := scope.OrganizationID
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), ids.New("usr")

	membership := ids.New("mem")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status,removed_at)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'EXISTING_PROVIDER_LINKED','REMOVED',now())`, membership, org, ids.New("pro")); err != nil {
		t.Fatal(err)
	}
	invitation := ids.New("pin")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_provider_invitations(id,organization_id,membership_id,provider_service,legal_name,email_normalized,phone_e164,invitation_token_hash,expires_at,created_by)VALUES($1,$2,$3,'driver-dispatch-delivery-service','Ada Driver','ada.driver@example.com','+2348000000001','h',now()+interval '1 day','seed')`, invitation, org, membership); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_leave_records(id,organization_id,membership_id,leave_type,start_at,end_at,reason)VALUES($1,$2,$3,'SICK',now(),now()+interval '1 day','hospital visit')`, ids.New("lev"), org, membership); err != nil {
		t.Fatal(err)
	}

	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	media := newFakeExportMedia()
	exportsSvc := exportsusecases.NewService(exportsusecases.Options{Pool: pool, Repository: exportsrepos.NewRepository(pool),
		Exporters: app.NewW5Exporters(pool), Media: media,
		Flags: exportsusecases.Flags{Enabled: true, WritesEnabled: true, WorkerEnabled: true}, RetentionTTL: 7 * 24 * time.Hour})
	cfg := config.Config{PrivacyRequestsEnabled: true, SecurityEventsEnabled: true, PrivacyErasureWorkerEnabled: true}
	gov := app.NewGovernanceServiceWith(cfg, pool, publisher, nil, securityevents.NewRecorder(pool, publisher), exportsSvc)

	// Restricted notes: sealed at rest, permission-gated at the route, read audited.
	if _, err := gov.AddRestrictedNote(ctx, scope, membership, governanceusecases.RestrictedNoteInput{Category: "MEDICAL", Note: "asthma inhaler"}); err != nil {
		t.Fatal(err)
	}
	if _, err := gov.AddRestrictedNote(ctx, scope, membership, governanceusecases.RestrictedNoteInput{Category: "SAFETY", Note: "near miss 2026-11"}); err != nil {
		t.Fatal(err)
	}
	if _, err := gov.AddRestrictedNote(ctx, scope, ids.New("mem"), governanceusecases.RestrictedNoteInput{Category: "MEDICAL", Note: "x"}); appCode(err) != "not_found" {
		t.Fatalf("note for a foreign membership = %v", err)
	}
	var stored string
	if err := pool.QueryRow(ctx, `SELECT note_sealed FROM fleet_partner_workforce_restricted_notes WHERE organization_id=$1 AND category='MEDICAL'`, org).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(stored, "fce1.w5test.") || strings.Contains(stored, "asthma") {
		t.Fatalf("restricted note stored in clear or without key id: %q", stored)
	}
	notes, err := gov.ListRestrictedNotes(ctx, scope, membership)
	if err != nil || len(notes) != 2 {
		t.Fatalf("list notes = %d %v", len(notes), err)
	}
	var reads int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND action='restricted_note.read' AND resource_id=$2`, org, membership).Scan(&reads)
	if reads != 1 {
		t.Fatalf("restricted note reads audited = %d, want 1", reads)
	}

	approve := func(requestType, subjectType, subject string) string {
		t.Helper()
		req, err := gov.SubmitPrivacyRequest(ctx, scope, governancemodels.PrivacyRequestInput{RequestType: requestType, SubjectType: subjectType, SubjectReference: subject, Reason: "subject request"})
		if err != nil {
			t.Fatal(err)
		}
		if _, err = gov.DecidePrivacyRequest(ctx, approver, req["id"].(string), governancemodels.PrivacyDecisionInput{Decision: "APPROVE", ExpectedVersion: v64(req, "version")}); err != nil {
			t.Fatal(err)
		}
		return req["id"].(string)
	}
	outbox := func(eventType, aggregate string) int {
		var n int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE event_type=$1 AND aggregate_id=$2`, eventType, aggregate).Scan(&n)
		return n
	}

	// Worker disabled: nothing runs.
	off := app.NewGovernanceServiceWith(config.Config{PrivacyRequestsEnabled: true}, pool, publisher, nil, nil, exportsSvc)
	exportID := approve("EXPORT", "PROVIDER", membership)
	if res, err := off.RunPrivacyExecutionPass(ctx, 50); err != nil || res.Claimed != 0 {
		t.Fatalf("disabled worker ran: %+v %v", res, err)
	}

	// EXPORT executes.
	if res, err := gov.RunPrivacyExecutionPass(ctx, 50); err != nil || res.Completed != 1 {
		t.Fatalf("export pass = %+v %v", res, err)
	}
	done, err := gov.GetPrivacyRequest(ctx, scope, exportID)
	if err != nil || done["status"] != "COMPLETED" || done["completion_source"] != "EXECUTION" || done["export_job_id"] == nil {
		t.Fatalf("export request = %v %v", done, err)
	}
	report, _ := json.Marshal(done["completion_report"])
	if !strings.Contains(string(report), `"recordsIncluded"`) || outbox("privacy_request.completed.v1", exportID) != 1 {
		t.Fatalf("export report/event missing: %s", report)
	}
	if _, err := exportsSvc.RunGenerationPass(ctx, exportsusecases.WorkerConfig{}); err != nil {
		t.Fatal(err)
	}
	var mediaID string
	var expires time.Time
	if err := pool.QueryRow(ctx, `SELECT media_file_id, expires_at FROM fleet_partner_export_jobs WHERE id=$1`, done["export_job_id"]).Scan(&mediaID, &expires); err != nil {
		t.Fatal(err)
	}
	file := string(media.files[mediaID])
	if !strings.Contains(file, "ada.driver@example.com") || !strings.Contains(file, "asthma inhaler") || !strings.Contains(file, "hospital visit") {
		t.Fatalf("privacy export missing subject data: %q", file)
	}
	if time.Until(expires) > 25*time.Hour {
		t.Fatalf("privacy export is not short-lived: expires %v", expires)
	}

	// ERASURE executes: personal fields anonymized, safety evidence retained.
	erasureID := approve("ERASURE", "PROVIDER", membership)
	if res, err := gov.RunPrivacyExecutionPass(ctx, 50); err != nil || res.Completed != 1 {
		t.Fatalf("erasure pass = %+v %v", res, err)
	}
	var email, legalName, reason string
	_ = pool.QueryRow(ctx, `SELECT email_normalized, legal_name FROM fleet_partner_provider_invitations WHERE id=$1`, invitation).Scan(&email, &legalName)
	_ = pool.QueryRow(ctx, `SELECT reason FROM fleet_partner_leave_records WHERE membership_id=$1`, membership).Scan(&reason)
	if strings.Contains(email, "ada") || legalName == "Ada Driver" || reason != "" {
		t.Fatalf("erasure left personal data: %q %q %q", email, legalName, reason)
	}
	var medicalErased, safetyKept int
	_ = pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE category='MEDICAL' AND note_sealed IS NULL), count(*) FILTER (WHERE category='SAFETY' AND note_sealed IS NOT NULL) FROM fleet_partner_workforce_restricted_notes WHERE membership_id=$1`, membership).Scan(&medicalErased, &safetyKept)
	if medicalErased != 1 || safetyKept != 1 {
		t.Fatalf("notes after erasure: medical erased %d, safety kept %d", medicalErased, safetyKept)
	}
	var anonymized, retained int
	_ = pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE action='ANONYMIZED'), count(*) FILTER (WHERE action='RETAINED') FROM fleet_partner_privacy_erasure_actions WHERE privacy_request_id=$1`, erasureID).Scan(&anonymized, &retained)
	erased, _ := gov.GetPrivacyRequest(ctx, scope, erasureID)
	if anonymized == 0 || retained != 1 || erased["status"] != "COMPLETED" || erased["completion_report"] == nil {
		t.Fatalf("erasure record: anonymized %d retained %d status %v", anonymized, retained, erased["status"])
	}

	// A legal hold placed after approval blocks the erasure at execution.
	held := ids.New("mem")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-taxi-service','TAXI',$3,'EXISTING_PROVIDER_LINKED','REMOVED')`, held, org, ids.New("pro")); err != nil {
		t.Fatal(err)
	}
	heldID := approve("ERASURE", "PROVIDER", held)
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_legal_holds(id,organization_id,scope_type,scope_reference,reason,created_by_actor_type,created_by_actor_id)VALUES($1,$2,'PROVIDER',$3,'Claim','ORGANIZATION_USER','legal')`, ids.New("lgh"), org, held); err != nil {
		t.Fatal(err)
	}
	if res, err := gov.RunPrivacyExecutionPass(ctx, 50); err != nil || res.Blocked != 1 {
		t.Fatalf("held erasure pass = %+v %v", res, err)
	}
	if got, _ := gov.GetPrivacyRequest(ctx, scope, heldID); got["status"] != "BLOCKED_BY_LEGAL_HOLD" {
		t.Fatalf("held erasure status = %v", got["status"])
	}

	// An active relationship fails the erasure, with a failure event.
	active := ids.New("mem")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-hauling-service','HAULING',$3,'EXISTING_PROVIDER_LINKED','ACTIVE')`, active, org, ids.New("pro")); err != nil {
		t.Fatal(err)
	}
	activeID := approve("ERASURE", "PROVIDER", active)
	if res, err := gov.RunPrivacyExecutionPass(ctx, 50); err != nil || res.Failed != 1 {
		t.Fatalf("active erasure pass = %+v %v", res, err)
	}
	got, _ := gov.GetPrivacyRequest(ctx, scope, activeID)
	if got["status"] != "APPROVED" || got["execution_status"] != "FAILED" || got["execution_error"] != "subject_relationship_active" || outbox("privacy_request.execution_failed.v1", activeID) != 1 {
		t.Fatalf("active erasure = %v", got)
	}
}
