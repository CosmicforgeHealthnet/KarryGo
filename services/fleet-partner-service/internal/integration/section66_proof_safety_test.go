package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	governancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	proofmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/models"
	proofrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/repositories"
	proofusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/safety"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

func section66Proof(pool *pgxpool.Pool, media platformclients.MediaContract) *proofusecases.Service {
	return proofusecases.NewService(proofusecases.Options{Pool: pool, Repository: proofrepos.NewRepository(pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: media,
		HashSecret: []byte("0123456789abcdef0123456789abcdef"), Flags: proofmodels.Flags{Policies: true, Records: true}})
}

// TestSection66_PROOF001_ForeignOrMisPurposedMediaIsRejectedWithoutAssociation:
// a proof backed by a file another organization owns, or by the
// organization's own file uploaded for a different purpose, is refused and
// no proof record or media verification is written; a proof file of the
// organization is accepted.
func TestSection66_PROOF001_ForeignOrMisPurposedMediaIsRejectedWithoutAssociation(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	scope, _ := section1921Scope(t, pool)
	other, _ := section1921Scope(t, pool)
	org := scope.OrganizationID
	media := sectionMedia{files: map[string]platformclients.FileMetadata{
		"own-proof":   {FileID: "own-proof", OwnerID: org, Purpose: "PROOF_IMAGE", UploadState: "COMPLETED", ScanState: "CLEAN"},
		"own-profile": {FileID: "own-profile", OwnerID: org, Purpose: "PROFILE_PHOTO", UploadState: "COMPLETED", ScanState: "CLEAN"},
		"foreign":     {FileID: "foreign", OwnerID: other.OrganizationID, Purpose: "PROOF_IMAGE", UploadState: "COMPLETED", ScanState: "CLEAN"},
	}}
	p := section66Proof(pool, media)
	_, snap, err := p.SavePolicy(ctx, scope, "", 0, proofmodels.Policy{PolicyScope: "ORGANIZATION", ScopeReference: org,
		RequiredProofTypes: json.RawMessage(`["PHOTO"]`), MinimumCount: 1, FailurePolicy: "BLOCK"})
	if err != nil {
		t.Fatal(err)
	}
	record := func(file, key string) (proofmodels.Record, error) {
		return p.CreateRecord(ctx, scope, proofmodels.RecordInput{PolicySnapshotReference: snap.ID, ProofType: "PHOTO", ShipmentID: "shp-s66-proof",
			ActorType: "PROVIDER", MediaFileID: file, SourceTimestamp: time.Now().UTC(), Source: "PROVIDER_APP", SourceVersion: 1, IdempotencyKey: key})
	}
	for _, tc := range []struct{ file, key string }{{"foreign", "s66-foreign"}, {"own-profile", "s66-profile"}} {
		if _, err = record(tc.file, tc.key); appStatus(err) != 403 {
			t.Fatalf("proof backed by %s = %v, want 403", tc.file, err)
		}
		if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_proof_records WHERE organization_id=$1 AND media_file_id=$2`, org, tc.file); n != 0 {
			t.Fatalf("rejected %s file was associated with %d proof records", tc.file, n)
		}
		if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_proof_verifications WHERE organization_id=$1 AND authority_reference=$2`, org, tc.file); n != 0 {
			t.Fatalf("rejected %s file was verified %d times", tc.file, n)
		}
	}
	accepted, err := record("own-proof", "s66-own")
	if err != nil || accepted.MediaFileID != "own-proof" || accepted.VerificationStatus != "VERIFIED" {
		t.Fatalf("own proof file = %+v err=%v", accepted, err)
	}
}

// TestSection66_PROOF002_CorrectionReferencesOriginalWhichStaysUnchanged: a
// correction is a new proof record that names the record it supersedes; the
// original is never modified, can be superseded only once, cannot be
// superseded across organizations or for a different subject, and refuses
// direct edits.
func TestSection66_PROOF002_CorrectionReferencesOriginalWhichStaysUnchanged(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	scope, _ := section1921Scope(t, pool)
	other, _ := section1921Scope(t, pool)
	p := section66Proof(pool, nil)
	snapshot := func(scopeOrg string) string {
		t.Helper()
		tc := scope
		if scopeOrg == other.OrganizationID {
			tc = other
		}
		_, snap, err := p.SavePolicy(ctx, tc, "", 0, proofmodels.Policy{PolicyScope: "ORGANIZATION", ScopeReference: scopeOrg,
			RequiredProofTypes: json.RawMessage(`["OTP"]`), MinimumCount: 1, FailurePolicy: "BLOCK"})
		if err != nil {
			t.Fatal(err)
		}
		return snap.ID
	}
	snap := snapshot(scope.OrganizationID)
	input := func(order, value, key, supersedes string) proofmodels.RecordInput {
		return proofmodels.RecordInput{PolicySnapshotReference: snap, ProofType: "OTP", OrderID: order, ActorType: "ORGANIZATION_USER", Value: value,
			SourceTimestamp: time.Now().UTC(), Source: "MANUAL", SourceVersion: 1, IdempotencyKey: key, SupersedesProofRecordID: supersedes}
	}
	original, err := p.CreateRecord(ctx, scope, input("order-s66", "123456", "s66-original", ""))
	if err != nil {
		t.Fatal(err)
	}
	correction, err := p.CreateRecord(ctx, scope, input("order-s66", "654321", "s66-correction", original.ID))
	if err != nil || correction.SupersedesProofRecordID != original.ID || correction.ID == original.ID {
		t.Fatalf("correction = %+v err=%v", correction, err)
	}
	reread, err := p.GetRecord(ctx, scope, original.ID)
	if err != nil || reread.Record.ValueHash != original.ValueHash || reread.Record.Version != original.Version ||
		reread.Record.SupersedesProofRecordID != "" || !reread.Record.CreatedAt.Equal(original.CreatedAt) {
		t.Fatalf("original after correction = %+v err=%v", reread, err)
	}
	if _, err = p.CreateRecord(ctx, scope, input("order-s66", "111111", "s66-second-correction", original.ID)); appStatus(err) != 409 {
		t.Fatalf("superseding an already superseded record = %v, want 409", err)
	}
	if _, err = p.CreateRecord(ctx, scope, input("order-other", "222222", "s66-wrong-subject", correction.ID)); appStatus(err) != 409 {
		t.Fatalf("correction for another subject = %v, want 409", err)
	}
	foreign := input("order-s66", "333333", "s66-foreign", correction.ID)
	foreign.PolicySnapshotReference = snapshot(other.OrganizationID)
	if _, err = p.CreateRecord(ctx, other, foreign); appStatus(err) != 404 {
		t.Fatalf("cross-tenant supersession = %v, want 404", err)
	}
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_proof_records SET value_hash='x' WHERE id=$1`, original.ID); err == nil {
		t.Fatal("the original proof record accepted an UPDATE")
	}
	if _, err = pool.Exec(ctx, `DELETE FROM fleet_partner_proof_records WHERE id=$1`, original.ID); err == nil {
		t.Fatal("the original proof record accepted a DELETE")
	}
}

// TestSection66_SAFE001_EvidenceIsImmutableAndCorrectedBySupersession:
// captured incident evidence cannot be overwritten or deleted; a correction
// is a new evidence record superseding the original, which stays as
// captured; and incident evidence is a protected retention class that
// privacy erasure can never remove.
func TestSection66_SAFE001_EvidenceIsImmutableAndCorrectedBySupersession(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	scope, branch := section1921Scope(t, pool)
	org := scope.OrganizationID
	media := sectionMedia{files: map[string]platformclients.FileMetadata{
		"photo-1": {FileID: "photo-1", OwnerID: org, UploadState: "COMPLETED", ScanState: "CLEAN"},
		"photo-2": {FileID: "photo-2", OwnerID: org, UploadState: "COMPLETED", ScanState: "CLEAN"},
		"photo-3": {FileID: "photo-3", OwnerID: org, UploadState: "COMPLETED", ScanState: "CLEAN"},
	}}
	ops := safety.NewOperationsService(safety.OperationsOptions{Pool: pool, Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		Media: media, Flags: safety.OperationsFlags{Reports: true, Incidents: true}})
	inc, err := ops.CreateIncident(ctx, scope, safety.Incident{BranchID: branch, IncidentType: "ACCIDENT", Severity: "HIGH", Description: "Rear-end collision"})
	if err != nil {
		t.Fatal(err)
	}
	original, err := ops.AddEvidence(ctx, scope, inc.ID, safety.Evidence{MediaFileID: "photo-1", HashMetadata: json.RawMessage(`{"sha256":"aaa"}`)})
	if err != nil {
		t.Fatal(err)
	}
	for name, statement := range map[string]string{
		"overwrite": `UPDATE fleet_partner_incident_evidence SET media_file_id='photo-9' WHERE id=$1`,
		"delete":    `DELETE FROM fleet_partner_incident_evidence WHERE id=$1`,
	} {
		if _, err = pool.Exec(ctx, statement, original.ID); err == nil {
			t.Fatalf("evidence %s was allowed", name)
		}
	}
	correction, err := ops.AddEvidence(ctx, scope, inc.ID, safety.Evidence{MediaFileID: "photo-2", SupersedesEvidenceID: original.ID,
		HashMetadata: json.RawMessage(`{"sha256":"bbb"}`)})
	if err != nil || correction.SupersedesEvidenceID != original.ID {
		t.Fatalf("correction = %+v err=%v", correction, err)
	}
	var media1, supersedes string
	if err = pool.QueryRow(ctx, `SELECT media_file_id,COALESCE(supersedes_evidence_id,'') FROM fleet_partner_incident_evidence WHERE id=$1`, original.ID).Scan(&media1, &supersedes); err != nil || media1 != "photo-1" || supersedes != "" {
		t.Fatalf("original evidence after correction media=%s supersedes=%q err=%v", media1, supersedes, err)
	}
	if err = pool.QueryRow(ctx, `SELECT COALESCE(supersedes_evidence_id,'') FROM fleet_partner_incident_evidence WHERE id=$1`, correction.ID).Scan(&supersedes); err != nil || supersedes != original.ID {
		t.Fatalf("stored correction supersedes=%q err=%v", supersedes, err)
	}
	if _, err = ops.AddEvidence(ctx, scope, inc.ID, safety.Evidence{MediaFileID: "photo-3", SupersedesEvidenceID: original.ID}); appStatus(err) != 409 {
		t.Fatalf("second supersession of the same evidence = %v, want 409", err)
	}
	if _, err = ops.AddEvidence(ctx, scope, inc.ID, safety.Evidence{MediaFileID: "photo-3", SupersedesEvidenceID: "ine_missing"}); appStatus(err) != 404 {
		t.Fatalf("superseding unknown evidence = %v, want 404", err)
	}
	protected := map[string]bool{}
	for _, class := range governancemodels.ProtectedRetentionClasses {
		protected[class] = true
	}
	if !protected["INCIDENT_EVIDENCE"] || !protected["SAFETY_EVIDENCE"] {
		t.Fatalf("incident evidence is not a protected retention class: %v", governancemodels.ProtectedRetentionClasses)
	}
}

// TestSection66_SAFE002_OverdueCorrectiveActionAnnouncedOnce: a corrective
// action whose due date passes while it is still open becomes OVERDUE and
// announces corrective_action.overdue exactly once, however many safety
// sweeps run afterwards.
func TestSection66_SAFE002_OverdueCorrectiveActionAnnouncedOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	scope, branch := section1921Scope(t, pool)
	org := scope.OrganizationID
	queue := jobs.NewQueue(pool)
	ops := safety.NewOperationsService(safety.OperationsOptions{Pool: pool, Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		Queue: queue, Flags: safety.OperationsFlags{Reports: true, Incidents: true, Workers: true}})
	inc, err := ops.CreateIncident(ctx, scope, safety.Incident{BranchID: branch, IncidentType: "ACCIDENT", Severity: "MEDIUM", Description: "Slip at depot"})
	if err != nil {
		t.Fatal(err)
	}
	investigator := scope
	investigator.OrganizationUserID = seedApprovalMember(t, pool, org, "rol_system_owner", "s66-investigator")
	investigator.ActorID = investigator.OrganizationUserID
	triaged, err := ops.TriageIncident(ctx, scope, inc.ID, inc.Version, safety.TriageInput{Severity: "MEDIUM", LocationReference: "depot", ImmediateActions: "Area dried"})
	if err != nil {
		t.Fatal(err)
	}
	contained, err := ops.ContainIncident(ctx, scope, inc.ID, triaged.Version, "Area cordoned")
	if err != nil {
		t.Fatal(err)
	}
	inv, _, err := ops.OpenInvestigation(ctx, scope, inc.ID, contained.Version, safety.InvestigationInput{InvestigatorUserID: investigator.OrganizationUserID, Scope: "Depot floor", EvidencePreservation: "Photos kept"})
	if err != nil {
		t.Fatal(err)
	}
	if inv, err = ops.SubmitFindings(ctx, investigator, inv.ID, inv.Version, safety.FindingsInput{Findings: "Leaking roof", RootCause: "Gutter blocked"}); err != nil {
		t.Fatal(err)
	}
	_, _, actions, err := ops.ApproveFindings(ctx, scope, inv.ID, inv.Version, []safety.CorrectiveAction{
		{ActionType: "FIX_GUTTER", OwnerUserID: scope.ActorID, DueAt: time.Now().UTC().Add(48 * time.Hour)},
		{ActionType: "TRAINING", OwnerUserID: scope.ActorID, DueAt: time.Now().UTC().Add(48 * time.Hour)},
	})
	if err != nil || len(actions) != 2 {
		t.Fatalf("approve findings actions=%d err=%v", len(actions), err)
	}
	late, onTime := actions[0], actions[1]
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_corrective_actions SET due_at=now()-interval '1 hour' WHERE id=$1`, late.ID); err != nil {
		t.Fatal(err)
	}

	worker := &jobs.Worker{Queue: queue, Metrics: observability.NewMetrics(), Owner: "s66-safety-" + ids.New("w"), PollInterval: 5 * time.Millisecond,
		LeaseDuration: time.Second, HeartbeatInterval: 100 * time.Millisecond, BatchSize: 5}
	ops.RegisterWorkers(worker)
	workerCtx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() { worker.Run(workerCtx); close(done) }()
	defer func() { cancel(); <-done }()
	for sweep := 0; sweep < 3; sweep++ {
		jobID, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: org, JobType: safety.JobSafetySweep,
			DedupeKey: "s66-safety:" + ids.New("sweep"), Payload: map[string]string{"organizationId": org}, MaxAttempts: 3})
		if err != nil {
			t.Fatal(err)
		}
		deadline := time.Now().Add(10 * time.Second)
		for countWhere(t, pool, `SELECT count(*) FROM fleet_partner_jobs WHERE id=$1 AND status='SUCCEEDED'`, jobID) == 0 {
			if time.Now().After(deadline) {
				t.Fatalf("safety sweep %d did not complete", sweep)
			}
			time.Sleep(20 * time.Millisecond)
		}
	}
	var status string
	if err = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_corrective_actions WHERE id=$1`, late.ID).Scan(&status); err != nil || status != "OVERDUE" {
		t.Fatalf("late action status=%s err=%v", status, err)
	}
	if err = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_corrective_actions WHERE id=$1`, onTime.ID).Scan(&status); err != nil || status == "OVERDUE" {
		t.Fatalf("on-time action status=%s err=%v", status, err)
	}
	if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='corrective_action.overdue.v1'`, late.ID); n != 1 {
		t.Fatalf("corrective_action.overdue events for the late action = %d, want exactly 1", n)
	}
	if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='corrective_action.overdue.v1'`, onTime.ID); n != 0 {
		t.Fatalf("corrective_action.overdue events for the on-time action = %d", n)
	}
}
