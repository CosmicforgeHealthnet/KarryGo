package integration_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	exportrepo "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/deadletters"
	"cosmicforge/logistics/services/fleet-partner-service/internal/scheduler"
)

// TestX2FeatureDeadLettersJoinTheRegister covers spec 57.7 for the
// feature-specific terminal-failure states: a row entering one opens one
// register entry (identifiers only), a move between two terminal states
// refreshes it, a replay resolves it, and the operator list shows each with
// its source type and table. Every mirrored table carries the trigger.
func TestX2FeatureDeadLettersJoinTheRegister(t *testing.T) {
	pool := testPool(t)
	ctx := t.Context()
	router := workerOperationsRouter(t, pool, jobs.NewQueue(pool), scheduler.NewRepository(pool))
	org := createOrganization(t, pool, "Feature DLQ Co", "RC-X2-DLQ-1")
	o := org.ID

	// Every source type in the Go register has its trigger installed.
	for _, source := range deadletters.SourceTypes() {
		switch source {
		case "JOB", "OUTBOX", "INBOX", "WEBHOOK_DELIVERY":
			continue
		}
		var n int
		if err := pool.QueryRow(ctx, `SELECT count(*) FROM pg_trigger WHERE tgname = $1`, "trg_x2_dead_letter_"+strings.ToLower(source)).Scan(&n); err != nil || n != 1 {
			t.Fatalf("trigger for %s: n=%d err=%v", source, n, err)
		}
	}

	statements := []string{
		// CRM notification: FAILED_PERMANENT, then DEAD_LETTER (same entry).
		`INSERT INTO fleet_partner_crm_notification_operations(id,organization_id,subject_type,subject_id,intent_type,idempotency_key,payload,recipient_reference)
		 VALUES('crmn_x2','` + o + `','CONTACT','cct_1','QUOTE_SENT','k1','{"email":"secret@example.com"}','secret@example.com')`,
		`UPDATE fleet_partner_crm_notification_operations SET status='FAILED_PERMANENT', safe_error_code='notification_rejected', attempts=3 WHERE id='crmn_x2'`,
		`UPDATE fleet_partner_crm_notification_operations SET status='DEAD_LETTER', attempts=4 WHERE id='crmn_x2'`,
		// Finance operation dead letter.
		`INSERT INTO fleet_partner_finance_operations(id,organization_id,subject_type,subject_id,operation_type,payload,idempotency_key,request_fingerprint,status,correlation_id,attempts,safe_error_code)
		 VALUES('fop_x2','` + o + `','WALLET','w1','ALLOCATE','{"note":"private"}','k2','fp','DEAD_LETTER','corr-1',7,'wallet_unavailable')`,
		// Payroll / invoice posting: FAILED is terminal for posting operations.
		`INSERT INTO fleet_partner_financial_posting_operations(id,organization_id,record_type,record_id,operation_type,idempotency_key,request_fingerprint)
		 VALUES('fpo_x2','` + o + `','PAYROLL_PERIOD','pp_1','PAYROLL_POST','k3','fp')`,
		`UPDATE fleet_partner_financial_posting_operations SET status='RETRY_SCHEDULED' WHERE id='fpo_x2'`,
		`UPDATE fleet_partner_financial_posting_operations SET status='FAILED', last_error_code='wallet_rejected' WHERE id='fpo_x2'`,
		// Export dead letter (replayed below through the repository).
		`INSERT INTO fleet_partner_export_jobs(id,organization_id,export_type,status,attempts,last_error_code) VALUES('exp_x2','` + o + `','ORDERS','DEAD_LETTER',5,'media_unavailable')`,
		// Synchronization projection (reconciliation_status column), case and event dead letter.
		`INSERT INTO fleet_partner_synchronization_projections(id,organization_id,projection_type,source_service,subject_reference,source_version,payload_hash,last_event_at,reconciliation_status)
		 VALUES('syp_x2','` + o + `','trip.updated','driver-taxi-service','trip_1',3,'h','2026-01-01','DEAD_LETTER')`,
		`INSERT INTO fleet_partner_synchronization_cases(id,organization_id,projection_id,reason,status) VALUES('syc_x2','` + o + `','syp_x2','GAP','DEAD_LETTER')`,
		`INSERT INTO fleet_partner_synchronization_dead_letters(id,organization_id,source_service,event_id,event_type,subject_reference,source_version,payload_hash)
		 VALUES('syd_x2','` + o + `','driver-taxi-service','evt_sync_1','trip.updated','trip_1',4,'h2')`,
		// W7 signed event delivery dead letter.
		`INSERT INTO fleet_partner_event_consumers(name,base_url) VALUES('x2-consumer','http://127.0.0.1:1')`,
		`INSERT INTO fleet_partner_outbox(id,event_type,schema_version,aggregate_type,aggregate_id,organization_id,payload) VALUES('evt_x2','x2.thing.v1',1,'thing','t1','` + o + `','{"personal":"data"}')`,
		`INSERT INTO fleet_partner_event_deliveries(consumer,event_id,event_type,aggregate_type,aggregate_id,organization_id,status,dead_lettered_at,attempts,last_error_redacted)
		 VALUES('x2-consumer','evt_x2','x2.thing.v1','thing','t1','` + o + `','DEAD_LETTERED',now(),9,'http_500')`,
	}
	for _, s := range statements {
		if _, err := pool.Exec(ctx, s); err != nil {
			t.Fatalf("%s: %v", s, err)
		}
	}

	type entry struct{ source, category, errorCode, payload string }
	read := func(source, sourceID string) (entry, int) {
		t.Helper()
		var e entry
		var n int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_dead_letter_messages WHERE source_type=$1 AND source_id=$2 AND resolved_at IS NULL`, source, sourceID).Scan(&n)
		_ = pool.QueryRow(ctx, `SELECT source_type,category,error_code,payload_redacted::text FROM fleet_partner_dead_letter_messages
			WHERE source_type=$1 AND source_id=$2 ORDER BY last_failed_at DESC LIMIT 1`, source, sourceID).Scan(&e.source, &e.category, &e.errorCode, &e.payload)
		return e, n
	}
	crm, n := read("CRM_NOTIFICATION", "crmn_x2")
	if n != 1 || crm.category != "QUOTE_SENT" || crm.errorCode != "notification_rejected" {
		t.Fatalf("crm entry = %+v (open %d)", crm, n)
	}
	if strings.Contains(crm.payload, "secret@example.com") {
		t.Fatalf("recipient reached the register: %s", crm.payload)
	}
	if e, n := read("FINANCE_OPERATION", "fop_x2"); n != 1 || strings.Contains(e.payload, "private") || e.errorCode != "wallet_unavailable" {
		t.Fatalf("finance entry = %+v (open %d)", e, n)
	}
	if e, n := read("FINANCIAL_POSTING", "fpo_x2"); n != 1 || e.category != "PAYROLL_POST" || !strings.Contains(e.payload, "pp_1") {
		t.Fatalf("posting entry = %+v (open %d)", e, n)
	}
	for _, c := range [][2]string{{"EXPORT", "exp_x2"}, {"SYNCHRONIZATION_PROJECTION", "syp_x2"}, {"SYNCHRONIZATION_CASE", "syc_x2"}, {"SYNCHRONIZATION_EVENT", "syd_x2"}} {
		if _, n := read(c[0], c[1]); n != 1 {
			t.Fatalf("%s %s open entries = %d, want 1", c[0], c[1], n)
		}
	}
	var deliveryID string
	_ = pool.QueryRow(ctx, `SELECT id::text FROM fleet_partner_event_deliveries WHERE consumer='x2-consumer' AND event_id='evt_x2'`).Scan(&deliveryID)
	if e, n := read("EVENT_DELIVERY", deliveryID); n != 1 || strings.Contains(e.payload, "personal") || !strings.Contains(e.payload, "x2-consumer") {
		t.Fatalf("event delivery entry = %+v (open %d)", e, n)
	}

	call := func(method, path string, body []byte) (int, map[string]any) {
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, signedInternalRequest(t, method, path, "admin-backoffice-service", body))
		out := map[string]any{}
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return rec.Code, out
	}
	code, listed := call(http.MethodGet, "/internal/fleet-partner/v1/operations/dead-letters?organizationId="+o, nil)
	items, _ := listed["data"].([]any)
	if code != http.StatusOK || len(items) != 8 {
		t.Fatalf("list = %d, %d items: %v", code, len(items), listed)
	}
	for _, raw := range items {
		item := raw.(map[string]any)
		if item["sourceTable"] == "" || item["sourceTable"] == nil {
			t.Fatalf("entry without sourceTable: %v", item)
		}
	}
	code, filtered := call(http.MethodGet, "/internal/fleet-partner/v1/operations/dead-letters?sourceType=crm_notification&organizationId="+o, nil)
	if got, _ := filtered["data"].([]any); code != http.StatusOK || len(got) != 1 || got[0].(map[string]any)["sourceTable"] != "fleet_partner_crm_notification_operations" {
		t.Fatalf("filtered list = %d %v", code, filtered)
	}
	if code, _ := call(http.MethodGet, "/internal/fleet-partner/v1/operations/dead-letters?sourceType=NOPE", nil); code != http.StatusUnprocessableEntity {
		t.Fatalf("unknown source type = %d", code)
	}

	// Replays through the owning code resolve their entries automatically.
	if err := exportrepo.NewRepository(pool).Replay(ctx, o, "exp_x2"); err != nil {
		t.Fatal(err)
	}
	replays := []string{
		`UPDATE fleet_partner_crm_notification_operations SET status='PENDING', attempts=0 WHERE id='crmn_x2'`,
		`UPDATE fleet_partner_synchronization_dead_letters SET status='REPLAYED', replayed_at=now() WHERE id='syd_x2'`,
		`UPDATE fleet_partner_event_deliveries SET status='PENDING', dead_lettered_at=NULL, attempts=0 WHERE id=` + deliveryID,
	}
	for _, s := range replays {
		if _, err := pool.Exec(ctx, s); err != nil {
			t.Fatalf("%s: %v", s, err)
		}
	}
	for _, c := range [][2]string{{"EXPORT", "exp_x2"}, {"CRM_NOTIFICATION", "crmn_x2"}, {"SYNCHRONIZATION_EVENT", "syd_x2"}, {"EVENT_DELIVERY", deliveryID}} {
		var note string
		_ = pool.QueryRow(ctx, `SELECT resolution_note FROM fleet_partner_dead_letter_messages WHERE source_type=$1 AND source_id=$2 AND resolved_at IS NOT NULL AND resolved_by='system'`, c[0], c[1]).Scan(&note)
		if !strings.HasPrefix(note, "Replayed:") {
			t.Fatalf("%s %s not resolved by replay (note %q)", c[0], c[1], note)
		}
	}
	// A second failure after replay opens a fresh entry.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_crm_notification_operations SET status='DEAD_LETTER' WHERE id='crmn_x2'`); err != nil {
		t.Fatal(err)
	}
	if _, n := read("CRM_NOTIFICATION", "crmn_x2"); n != 1 {
		t.Fatalf("re-failed notification open entries = %d", n)
	}
	// Operator resolution works for a feature entry, audited.
	var postingEntry string
	_ = pool.QueryRow(ctx, `SELECT id FROM fleet_partner_dead_letter_messages WHERE source_type='FINANCIAL_POSTING' AND source_id='fpo_x2'`).Scan(&postingEntry)
	if code, out := call(http.MethodPost, "/internal/fleet-partner/v1/operations/dead-letters/"+postingEntry+"/resolve", []byte(`{"resolutionNote":"Posted manually in wallet"}`)); code != http.StatusOK || out["data"].(map[string]any)["sourceType"] != "FINANCIAL_POSTING" {
		t.Fatalf("resolve = %d %v", code, out)
	}
}
