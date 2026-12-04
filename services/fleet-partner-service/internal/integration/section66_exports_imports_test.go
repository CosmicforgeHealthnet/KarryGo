package integration_test

// Section 66 EXP-001, IMP-001 and IMP-002.

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	bulkmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/models"
	bulkrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/repositories"
	bulkusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/usecases"
	exportsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/models"
	exportsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/repositories"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

func section66ExportService(f *exportsFixture, exporter exportsusecases.Exporter) *exportsusecases.Service {
	return exportsusecases.NewService(exportsusecases.Options{
		Pool: f.pool, Repository: exportsrepos.NewRepository(f.pool),
		Exporters: map[string]exportsusecases.Exporter{exporter.Type(): exporter}, Media: f.media,
		Metrics: observability.NewMetrics(),
		Flags:   exportsusecases.Flags{Enabled: true, WritesEnabled: true, WorkerEnabled: true},
		MaxRows: 10, RetentionTTL: time.Hour, Now: time.Now,
		// The production requester re-check (internal/app wiring).
		Requesters: app.NewExportRequesterAuthority(f.pool),
	})
}

// TestSection66_EXP001_RequesterLosesPermissionWhileQueuedGetsNoFile: an
// owner queues an export, then loses the role (and, separately, another
// requester is suspended) before the worker runs. The worker generates no
// file for them: the job is dead-lettered with requester_not_authorized and
// nothing reaches media. A requester who keeps the role, and a workflow
// export (privacy request), still complete.
func TestSection66_EXP001_RequesterLosesPermissionWhileQueuedGetsNoFile(t *testing.T) {
	f := newExportsFixture(t, "S66 Export Snapshot Co", "RC-S66-EXP001", nil)
	service := section66ExportService(f, &fakeExporter{rows: [][]string{{"1", "Alpha"}}})
	ctx := context.Background()
	revoked := seedApprovalMember(t, f.pool, f.orgID, "rol_system_owner", "s66exp-revoked")
	suspended := seedApprovalMember(t, f.pool, f.orgID, "rol_system_owner", "s66exp-suspended")
	kept := seedApprovalMember(t, f.pool, f.orgID, "rol_system_owner", "s66exp-kept")

	request := func(member, key string) exportsmodels.Job {
		t.Helper()
		job, err := service.RequestExport(ctx, exportsusecases.RequestExportInput{
			Actor: f.actor(member), ExportType: exportsmodels.TypeOrders, IdempotencyKey: key})
		if err != nil {
			t.Fatalf("request export: %v", err)
		}
		return job
	}
	lost := request(revoked, "s66-exp-revoked")
	paused := request(suspended, "s66-exp-suspended")
	fine := request(kept, "s66-exp-kept")
	workflow, err := service.RequestSystemExport(ctx, f.orgID, exportsmodels.TypeOrders, map[string]any{}, "s66-exp-workflow", "privacy-worker")
	if err != nil {
		t.Fatalf("system export: %v", err)
	}

	// While queued: one requester's role is removed, another is suspended.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_role_bindings SET revoked_at=now() WHERE organization_id=$1 AND organization_user_id=$2`, f.orgID, revoked); err != nil {
		t.Fatal(err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organization_users SET status='SUSPENDED' WHERE organization_id=$1 AND id=$2`, f.orgID, suspended); err != nil {
		t.Fatal(err)
	}

	result, err := service.RunGenerationPass(ctx, exportsusecases.WorkerConfig{Owner: genOwner, Lease: time.Minute, MaxAttempts: 8})
	if err != nil {
		t.Fatal(err)
	}
	if result.Claimed != 4 || result.Completed != 2 || result.DeadLettered != 2 {
		t.Fatalf("generation result = %+v, want 4 claimed, 2 completed, 2 dead-lettered", result)
	}
	for _, job := range []exportsmodels.Job{lost, paused} {
		got, err := service.Get(ctx, f.orgID, job.ID)
		if err != nil {
			t.Fatal(err)
		}
		if got.Status != exportsmodels.StatusDeadLetter || got.LastErrorCode != "requester_not_authorized" || got.MediaFileID != "" {
			t.Fatalf("export of a requester who lost access: status=%s code=%s media=%q", got.Status, got.LastErrorCode, got.MediaFileID)
		}
		if f.media.content("mobj_"+job.ID) != nil {
			t.Fatalf("a file was written for %s", job.ID)
		}
	}
	for _, job := range []exportsmodels.Job{fine, workflow} {
		if got, _ := service.Get(ctx, f.orgID, job.ID); got.Status != exportsmodels.StatusReady {
			t.Fatalf("authorised export %s status = %s, want READY", job.ID, got.Status)
		}
	}
	// A dead-lettered job is not retried by later passes, and a replay
	// re-checks rather than generating.
	if err := service.Replay(ctx, f.orgID, lost.ID); err != nil {
		t.Fatalf("replay: %v", err)
	}
	if _, err := service.RunGenerationPass(ctx, exportsusecases.WorkerConfig{Owner: genOwner, Lease: time.Minute, MaxAttempts: 8}); err != nil {
		t.Fatal(err)
	}
	if got, _ := service.Get(ctx, f.orgID, lost.ID); got.Status != exportsmodels.StatusDeadLetter || f.media.content("mobj_"+lost.ID) != nil {
		t.Fatalf("replayed export of a revoked requester = %s; no file may be produced", got.Status)
	}
}

// TestSection66_EXP001_BranchConfinedRequesterIsPinnedToApprovedBranch: the
// job captures the approved scope at request time. A branch-confined
// requester cannot queue an organization-wide or another branch's export,
// and a single-branch requester's export is pinned to that branch.
func TestSection66_EXP001_BranchConfinedRequesterIsPinnedToApprovedBranch(t *testing.T) {
	f := newExportsFixture(t, "S66 Export Branch Co", "RC-S66-EXP001B", nil)
	service := section66ExportService(f, &fakeExporter{rows: [][]string{{"1", "Alpha"}}})
	ctx := context.Background()
	branchA := seedBranch(t, f.pool, f.orgID, "S66 Exp A")
	branchB := seedBranch(t, f.pool, f.orgID, "S66 Exp B")
	member := seedApprovalMember(t, f.pool, f.orgID, "rol_system_owner", "s66exp-branch")
	confined := f.actor(member)
	confined.PermittedBranchIDs = []string{branchA}

	if _, err := service.RequestExport(ctx, exportsusecases.RequestExportInput{Actor: confined, BranchID: branchB,
		ExportType: exportsmodels.TypeOrders, IdempotencyKey: "s66-exp-b"}); apperrors.From(err).Status != 403 {
		t.Fatalf("another branch's export = %v, want 403", err)
	}
	job, err := service.RequestExport(ctx, exportsusecases.RequestExportInput{Actor: confined,
		ExportType: exportsmodels.TypeOrders, IdempotencyKey: "s66-exp-pinned"})
	if err != nil || job.BranchID != branchA {
		t.Fatalf("single-branch requester export = %+v, %v; want pinned to %s", job.BranchID, err, branchA)
	}
	confined.PermittedBranchIDs = []string{branchA, branchB}
	if _, err := service.RequestExport(ctx, exportsusecases.RequestExportInput{Actor: confined,
		ExportType: exportsmodels.TypeOrders, IdempotencyKey: "s66-exp-wide"}); apperrors.From(err).Status != 400 {
		t.Fatalf("multi-branch requester without branchId = %v, want 400", err)
	}
}

// TestSection66_IMP001_FileChangedAfterValidationCommitRejected: the file is
// validated, then replaced before commit. The commit command is refused with
// import_file_changed and no row reaches the target domain; a change slipped
// in between the command and the worker is refused by the worker too.
func TestSection66_IMP001_FileChangedAfterValidationCommitRejected(t *testing.T) {
	f := newGenericImportsFixture(t, "S66 Import Hash Co", "RC-S66-IMP001")
	ctx := context.Background()
	job := f.create(t, bulkmodels.TypePrivateOrder, privateOrderCSV, bulkmodels.ModeCommit)
	if result := f.validate(t, job.ID); result.Validated != 1 {
		t.Fatalf("validation = %+v", result)
	}
	tampered := "rowReference,customerId,serviceCatalogItemId,timezone\nrow-1,cus-EVIL,sci-1,Africa/Lagos\nrow-2,cus-2,sci-2,Africa/Lagos\n"
	f.media.file = bulkusecases.MediaFile{Format: "CSV", ContentType: "text/csv", SizeBytes: int64(len(tampered)), Content: []byte(tampered)}

	_, err := f.service.Commit(ctx, f.actor(f.membershipID), job.ID)
	if err == nil || string(apperrors.From(err).Code) != "import_file_changed" {
		t.Fatalf("commit after the file changed = %v, want import_file_changed", err)
	}
	if current, _, _ := f.service.GetGeneric(ctx, f.actor(f.membershipID), job.ID); current.Status != bulkmodels.StatusValidated {
		t.Fatalf("status after refused commit = %s, want VALIDATED", current.Status)
	}

	// Restore the validated file, queue the commit, then swap the file before
	// the worker runs: the worker refuses as well.
	f.media.file = bulkusecases.MediaFile{Format: "CSV", ContentType: "text/csv", SizeBytes: int64(len(privateOrderCSV)), Content: []byte(privateOrderCSV)}
	if _, err := f.service.Commit(ctx, f.actor(f.membershipID), job.ID); err != nil {
		t.Fatalf("commit with the validated file: %v", err)
	}
	f.media.file = bulkusecases.MediaFile{Format: "CSV", ContentType: "text/csv", SizeBytes: int64(len(tampered)), Content: []byte(tampered)}
	if _, err := f.service.RunCommitPass(ctx, bulkusecases.GenericWorkerConfig{Owner: "s66-imp001", Lease: 5 * time.Second, MaxAttempts: 3}); err != nil {
		t.Fatal(err)
	}
	if f.orders.calls != 0 {
		t.Fatalf("rows committed from a changed file: %d", f.orders.calls)
	}
	current, _, _ := f.service.GetGeneric(ctx, f.actor(f.membershipID), job.ID)
	if current.Status == bulkmodels.StatusCommitted || current.CommittedRows != 0 {
		t.Fatalf("job after worker refusal = %s committed=%d", current.Status, current.CommittedRows)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_bulk_imports WHERE id=$1 AND last_error_code='file_fingerprint_changed'`, job.ID); n != 1 {
		t.Fatal("the worker refusal must record file_fingerprint_changed")
	}
}

// crashingImportAdapter commits through the real test adapter and then
// "crashes" (panics) once the given number of rows has reached the target,
// before the import row is marked COMMITTED -- the worst point to die.
type crashingImportAdapter struct {
	genericTestOrdersAdapter
	after   int
	commits *int
}

func (a crashingImportAdapter) Commit(ctx context.Context, t tenant.Context, correlationID string, data map[string]any) (string, error) {
	ref, err := a.genericTestOrdersAdapter.Commit(ctx, t, correlationID, data)
	*a.commits++
	if *a.commits == a.after {
		panic("simulated worker crash mid-batch")
	}
	return ref, err
}

// TestSection66_IMP002_CrashMidBatchResumesWithoutDuplicates: a commit pass
// dies after the third of six rows reached the target domain but before
// that row was marked committed. When the lease expires a new worker
// resumes: rows already marked committed are not offered again, the row in
// flight is replayed idempotently under its correlation id, the remaining
// rows commit, and the target holds exactly six records.
func TestSection66_IMP002_CrashMidBatchResumesWithoutDuplicates(t *testing.T) {
	f := newGenericImportsFixture(t, "S66 Import Resume Co", "RC-S66-IMP002")
	ctx := context.Background()
	csv := "rowReference,customerId,serviceCatalogItemId,timezone\n"
	for i := 1; i <= 6; i++ {
		csv += fmt.Sprintf("s66-row-%d,cus-%d,sci-%d,Africa/Lagos\n", i, i, i)
	}
	job := f.create(t, bulkmodels.TypePrivateOrder, csv, bulkmodels.ModeCommit)
	if result := f.validate(t, job.ID); result.Validated != 1 {
		t.Fatalf("validation = %+v", result)
	}
	if _, err := f.service.Commit(ctx, f.actor(f.membershipID), job.ID); err != nil {
		t.Fatal(err)
	}

	commits := 0
	crashing := bulkusecases.NewService(bulkusecases.Options{
		Pool: f.pool, Repository: bulkrepos.NewRepository(f.pool), Media: f.media, Orders: f.orders,
		Flags:    bulkusecases.Flags{Enabled: true, WritesEnabled: true, WorkerEnabled: true},
		MaxBytes: 1 << 20, MaxRows: 100,
		Adapters: map[string]bulkusecases.Adapter{bulkmodels.TypePrivateOrder: crashingImportAdapter{
			genericTestOrdersAdapter: genericTestOrdersAdapter{orders: f.orders}, after: 3, commits: &commits}},
		GenericFlags: bulkusecases.GenericFlags{Enabled: true, WritesEnabled: true, CommitWorker: true},
	})
	crashed := func() (panicked bool) {
		defer func() { panicked = recover() != nil }()
		_, _ = crashing.RunCommitPass(ctx, bulkusecases.GenericWorkerConfig{Owner: "s66-dying-worker", Lease: time.Minute, MaxAttempts: 5})
		return false
	}()
	if !crashed {
		t.Fatal("the simulated crash did not happen")
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_bulk_import_rows WHERE import_id=$1 AND status='COMMITTED'`, job.ID); n != 2 {
		t.Fatalf("rows marked committed before the crash = %d, want 2", n)
	}
	// While the dead worker's lease is live, nobody else takes the job.
	if result, _ := f.service.RunCommitPass(ctx, bulkusecases.GenericWorkerConfig{Owner: "s66-early", Lease: time.Minute, MaxAttempts: 5}); result.Claimed != 0 {
		t.Fatalf("a live lease was stolen: %+v", result)
	}
	// The lease expires; a healthy worker resumes.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_bulk_imports SET lease_expires_at=now()-interval '1 second' WHERE id=$1`, job.ID); err != nil {
		t.Fatal(err)
	}
	result, err := f.service.RunCommitPass(ctx, bulkusecases.GenericWorkerConfig{Owner: "s66-resumer", Lease: time.Minute, MaxAttempts: 5})
	if err != nil || result.Claimed != 1 || result.Committed != 1 {
		t.Fatalf("resume pass = %+v, %v", result, err)
	}

	f.orders.mu.Lock()
	distinct := len(f.orders.refs)
	calls := f.orders.calls
	f.orders.mu.Unlock()
	if distinct != 6 {
		t.Fatalf("target records = %d, want exactly 6 (no duplicate, none lost)", distinct)
	}
	// Two rows done before the crash are never resubmitted: 3 calls before the
	// crash + 4 on resume (the in-flight row replayed idempotently + 3 new).
	if calls != 7 {
		t.Fatalf("adapter calls = %d, want 7 (committed rows must not be resubmitted)", calls)
	}
	current, rows, err := f.service.GetGeneric(ctx, f.actor(f.membershipID), job.ID)
	if err != nil {
		t.Fatal(err)
	}
	if current.Status != bulkmodels.StatusCommitted || current.CommittedRows != 6 {
		t.Fatalf("job after resume = %s committed=%d, want COMMITTED 6", current.Status, current.CommittedRows)
	}
	seen := map[string]bool{}
	for _, row := range rows {
		if row.Status != bulkmodels.RowStatusCommitted || row.GeneratedSubjectReference == "" || seen[row.GeneratedSubjectReference] {
			t.Fatalf("row %s status=%s subject=%q", row.ExternalReference, row.Status, row.GeneratedSubjectReference)
		}
		seen[row.GeneratedSubjectReference] = true
	}
	if !strings.HasPrefix(rows[0].GeneratedSubjectReference, "ord_") {
		t.Fatalf("unexpected subject reference %q", rows[0].GeneratedSubjectReference)
	}
}
