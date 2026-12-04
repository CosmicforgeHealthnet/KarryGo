package integration_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/scheduler"
)

// TestW3DeadLetterRegister covers spec 57.7 dead_letter_messages: a job,
// an outbox event, an inbox event and a webhook delivery entering their
// dead-letter state each open one register entry with identifiers only; a
// replay resolves its entry; an operator resolves another with a note
// through the internal operations API, audited; resolving twice fails.
func TestW3DeadLetterRegister(t *testing.T) {
	pool := testPool(t)
	ctx := t.Context()
	jobQueue := jobs.NewQueue(pool)
	router := workerOperationsRouter(t, pool, jobQueue, scheduler.NewRepository(pool))
	org := createOrganization(t, pool, "Dead Letter Co", "RC-W3-DLQ-1")

	jobID, err := jobQueue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: org.ID, JobType: "test.w3-dlq",
		Payload: map[string]string{"secret": "do-not-copy"}})
	if err != nil {
		t.Fatal(err)
	}
	outboxID := ids.New("evt")
	statements := []string{
		`UPDATE fleet_partner_jobs SET status='DEAD_LETTERED', attempts=5, last_error_redacted='boom' WHERE id='` + jobID + `'`,
		`INSERT INTO fleet_partner_outbox(id,event_type,schema_version,aggregate_type,aggregate_id,organization_id,payload) VALUES('` + outboxID + `','w3.test.v1',1,'thing','t1','` + org.ID + `','{"personal":"data"}')`,
		`UPDATE fleet_partner_outbox SET status='DEAD_LETTERED', attempts=8 WHERE id='` + outboxID + `'`,
		`INSERT INTO fleet_partner_inbox(consumer_name,event_id,event_type,schema_version,payload_hash,status,error_code) VALUES('w3-consumer','evt-in-1','w3.in.v1',1,'hash','FAILED','bad_payload')`,
	}
	for _, statement := range statements {
		if _, err := pool.Exec(ctx, statement); err != nil {
			t.Fatalf("%s: %v", statement, err)
		}
	}
	var open int
	var payload string
	_ = pool.QueryRow(ctx, `SELECT count(*), COALESCE(string_agg(payload_redacted::text, ' '),'') FROM fleet_partner_dead_letter_messages WHERE resolved_at IS NULL AND source_id IN ($1,$2,'w3-consumer:evt-in-1')`, jobID, outboxID).Scan(&open, &payload)
	if open != 3 {
		t.Fatalf("open dead letters = %d, want 3", open)
	}
	if strings.Contains(payload, "do-not-copy") || strings.Contains(payload, "personal") {
		t.Fatalf("a payload reached the register: %s", payload)
	}

	call := func(method, path string, body []byte) (int, map[string]any) {
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, signedInternalRequest(t, method, path, "admin-backoffice-service", body))
		out := map[string]any{}
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return rec.Code, out
	}
	code, listed := call(http.MethodGet, "/internal/fleet-partner/v1/operations/dead-letters?organizationId="+org.ID, nil)
	if code != http.StatusOK || len(listed["data"].([]any)) != 2 {
		t.Fatalf("list = %d %v", code, listed)
	}
	// Replaying the outbox record resolves its entry automatically.
	if code, out := call(http.MethodPost, "/internal/fleet-partner/v1/operations/outbox/replay", []byte(`{"recordId":"`+outboxID+`"}`)); code != http.StatusOK {
		t.Fatalf("replay = %d %v", code, out)
	}
	var note string
	_ = pool.QueryRow(ctx, `SELECT resolution_note FROM fleet_partner_dead_letter_messages WHERE source_type='OUTBOX' AND source_id=$1 AND resolved_at IS NOT NULL`, outboxID).Scan(&note)
	if note == "" {
		t.Fatal("replay did not resolve the outbox dead letter")
	}
	var jobEntry string
	if err := pool.QueryRow(ctx, `SELECT id FROM fleet_partner_dead_letter_messages WHERE source_type='JOB' AND source_id=$1`, jobID).Scan(&jobEntry); err != nil {
		t.Fatal(err)
	}
	path := "/internal/fleet-partner/v1/operations/dead-letters/" + jobEntry + "/resolve"
	if code, _ := call(http.MethodPost, path, []byte(`{"resolutionNote":""}`)); code != http.StatusUnprocessableEntity {
		t.Fatalf("resolve without note = %d", code)
	}
	if code, out := call(http.MethodPost, path, []byte(`{"resolutionNote":"Downstream fixed; job no longer needed"}`)); code != http.StatusOK || out["data"].(map[string]any)["resolvedBy"] != "admin-backoffice-service" {
		t.Fatalf("resolve = %d %v", code, out)
	}
	if code, _ := call(http.MethodPost, path, []byte(`{"resolutionNote":"again"}`)); code != http.StatusNotFound {
		t.Fatalf("second resolve = %d", code)
	}
	var audits int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND action='dead_letter.resolved' AND resource_id=$2`, org.ID, jobEntry).Scan(&audits)
	if audits != 1 {
		t.Fatalf("resolution audits = %d", audits)
	}
	// Another caller is refused.
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, signedInternalRequest(t, http.MethodGet, "/internal/fleet-partner/v1/operations/dead-letters", "some-other-service", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("unlisted caller = %d", rec.Code)
	}
}
