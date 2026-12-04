package admininvestigations_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/admininvestigations"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

type fakeLifecycle struct {
	status string // current organization status
	calls  []string
}

func (f *fakeLifecycle) TransitionTx(_ context.Context, _ pgx.Tx, org, target, reason, staff, decision string) error {
	allowed := (f.status == "ACTIVE" && target == "RESTRICTED") || (f.status == "RESTRICTED" && target == "ACTIVE")
	if !allowed {
		return admininvestigations.ErrTransitionRefused
	}
	f.calls = append(f.calls, org+":"+target+":"+reason)
	f.status = target
	return nil
}

type fakeExporter struct{ keys []string }

func (f *fakeExporter) RequestAuditExport(_ context.Context, org, start, end, key, staff string) (string, error) {
	f.keys = append(f.keys, org+"|"+start+"|"+end+"|"+key)
	return "exp_1", nil
}

// TestPostgresFleetPlatformCommandsRecordOnTheCase covers spec 60.7: a
// platform emergency restriction, its lift and an audit export, each recorded
// on the justifying investigation case (case state kept, version +1), with
// refused transitions and closed cases rejected.
func TestPostgresFleetPlatformCommandsRecordOnTheCase(t *testing.T) {
	e := setup(t)
	ctx := context.Background()
	importContext(t, e, "organizations", e.orgA, e.scope, e.svc.Spec.Capability, e.svc.Spec.ReadCapability)
	open := e.command("OPEN_INVESTIGATION", "INV-PLAT-"+uuid.NewString(), 0)
	open.SubjectKind, open.SubjectID = "organizations", e.orgA
	open.Params = map[string]string{"category": "SAFETY", "severity": "HIGH", "occurred_on": "2026-11-01"}
	if _, err := e.svc.Execute(ctx, e.actor, purpose, e.scope, open); err != nil {
		t.Fatal(err)
	}
	life := &fakeLifecycle{status: "ACTIVE"}
	exp := &fakeExporter{}
	executor := admininvestigations.Executor{Organizations: life, Exports: exp}

	apply := func(action string, version int64, params map[string]string) (admincommand.Transition, error) {
		t.Helper()
		cmd := e.command(action, open.CaseRef, version)
		cmd.SubjectKind, cmd.SubjectID, cmd.Params = "organizations", e.orgA, params
		tx, err := e.db.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		tr, err := executor.Apply(ctx, tx, admincommand.Execution{Command: cmd, DecisionID: uuid.NewString(), Staff: "staff-a", Scope: e.scope, Now: time.Now().UTC()})
		if err != nil {
			tx.Rollback(ctx)
			return tr, err
		}
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
		return tr, nil
	}

	tr, err := apply("RESTRICT_ORGANIZATION", 1, map[string]string{"reason": "SAFETY_CONCERN"})
	if err != nil || tr.Outcome != "ORGANIZATION_RESTRICTED_SAFETY_CONCERN" || tr.PriorState != "OPEN" || tr.ResultingState != "OPEN" || tr.PriorVersion != 1 {
		t.Fatalf("restrict = %+v %v", tr, err)
	}
	if life.status != "RESTRICTED" {
		t.Fatal("organization was not restricted")
	}
	// A stale version is a conflict; restricting twice is refused.
	if _, err := apply("RESTRICT_ORGANIZATION", 1, map[string]string{"reason": "SAFETY_CONCERN"}); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatal("stale version accepted", err)
	}
	if _, err := apply("RESTRICT_ORGANIZATION", 2, map[string]string{"reason": "FRAUD_SIGNAL"}); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("second restriction accepted", err)
	}
	// Audit export queued under a key derived from the command.
	if tr, err = apply("REQUEST_AUDIT_EXPORT", 2, map[string]string{"period_start": "2026-10-01", "period_end": "2026-10-31"}); err != nil || tr.Outcome != "AUDIT_EXPORT_REQUESTED" {
		t.Fatalf("audit export = %+v %v", tr, err)
	}
	if len(exp.keys) != 1 {
		t.Fatal("audit export not requested")
	}
	if _, err := apply("REQUEST_AUDIT_EXPORT", 3, map[string]string{"period_start": "2026-11-01", "period_end": "2026-10-01"}); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("inverted period accepted", err)
	}
	// Close the case; the lift is still possible afterwards, an export is not.
	if _, err := e.db.Exec(ctx, `UPDATE fleet_partner_admin_investigations SET state='CLOSED',finding='SUBSTANTIATED',closure='RESOLVED' WHERE case_ref=$1`, open.CaseRef); err != nil {
		t.Fatal(err)
	}
	if _, err := apply("REQUEST_AUDIT_EXPORT", 3, map[string]string{"period_start": "2026-10-01", "period_end": "2026-10-31"}); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("export on a closed case accepted", err)
	}
	if tr, err = apply("LIFT_ORGANIZATION_RESTRICTION", 3, nil); err != nil || tr.Outcome != "ORGANIZATION_RESTRICTION_LIFTED" || life.status != "ACTIVE" {
		t.Fatalf("lift = %+v %v status=%s", tr, err, life.status)
	}
	var history int
	if err := e.db.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_admin_investigation_history WHERE case_ref=$1 AND action IN('RESTRICT_ORGANIZATION','REQUEST_AUDIT_EXPORT','LIFT_ORGANIZATION_RESTRICTION')`, open.CaseRef).Scan(&history); err != nil || history != 3 {
		t.Fatalf("case history rows = %d %v", history, err)
	}
	// Unconfigured executors reject the platform commands.
	tx, _ := e.db.Begin(ctx)
	cmd := e.command("RESTRICT_ORGANIZATION", open.CaseRef, 4)
	cmd.SubjectKind, cmd.SubjectID, cmd.Params = "organizations", e.orgA, map[string]string{"reason": "SAFETY_CONCERN"}
	_, err = admininvestigations.Executor{}.Apply(ctx, tx, admincommand.Execution{Command: cmd, DecisionID: uuid.NewString(), Staff: "staff-a", Scope: e.scope, Now: time.Now().UTC()})
	tx.Rollback(ctx)
	if !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("unconfigured executor accepted a platform command", err)
	}
}
