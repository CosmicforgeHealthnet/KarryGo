package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// TestW7PayrollCalculationJobKeyedByInputsAndInvalidatedOnChange proves the
// durable payroll-calculation job is keyed periodId:inputHash (same inputs,
// one job), runs the calculation, and that an input change before approval
// produces a new job for the new inputs.
func TestW7PayrollCalculationJobKeyedByInputsAndInvalidatedOnChange(t *testing.T) {
	pool := testPool(t)
	scope, branch, _ := section2223Scope(t, pool)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)
	svc := financeopsusecases.NewService(financeopsusecases.Options{
		Store: financeopsrepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		Wallet: &sectionPosting{}, Queue: queue,
		Flags: financeopsmodels.Flags{Compensation: true, Payroll: true, Workers: true},
	})
	approver := scope
	approver.ActorID = "usr_w7_approver"
	approver.OrganizationUserID = approver.ActorID
	seedCompletedAssignment(t, pool, scope, branch)
	rule, err := svc.CreateCompensationRule(ctx, scope, financeopsmodels.CompensationRuleInput{Name: "Per job", RuleType: "PER_JOB", Currency: "NGN",
		CalculationConfiguration: json.RawMessage(`{"amountMinor":700}`), EffectiveFrom: time.Now().UTC().AddDate(0, 0, -7)})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CompensationRuleCommand(ctx, approver, rule["id"].(string), "approve", v64(rule, "version")); err != nil {
		t.Fatal(err)
	}
	period, err := svc.CreatePayrollPeriod(ctx, scope, financeopsmodels.PayrollPeriodInput{BranchID: branch, Currency: "NGN",
		PeriodStart: time.Now().UTC().AddDate(0, 0, -1), PeriodEnd: time.Now().UTC().AddDate(0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	periodID := period["id"].(string)
	first, err := svc.EnqueuePayrollCalculation(ctx, scope.OrganizationID, periodID)
	if err != nil || first == "" {
		t.Fatalf("enqueue: %q %v", first, err)
	}
	again, _ := svc.EnqueuePayrollCalculation(ctx, scope.OrganizationID, periodID)
	if again != first {
		t.Fatalf("same inputs must reuse the job: %s vs %s", again, first)
	}
	worker := &jobs.Worker{Queue: queue, Metrics: observability.NewMetrics(), Owner: "w7-payroll", LeaseDuration: time.Minute, HeartbeatInterval: 10 * time.Second, PollInterval: time.Hour}
	svc.RegisterWorkers(worker)
	runJobs(t, ctx, queue, worker)
	var status string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_payroll_periods WHERE id=$1`, periodID).Scan(&status)
	if status != "CALCULATED" {
		t.Fatalf("period status after job = %s", status)
	}
	// An input changes before approval: a new completed assignment.
	seedCompletedAssignment(t, pool, scope, branch)
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organizations SET status='ACTIVE' WHERE id=$1`, scope.OrganizationID); err != nil {
		t.Fatal(err)
	}
	if err := svc.ScheduleMaintenance(ctx); err != nil {
		t.Fatal(err)
	}
	var pending int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_jobs WHERE job_type='SECTION22_PAYROLL_CALCULATION' AND status='PENDING' AND organization_id=$1`, scope.OrganizationID).Scan(&pending)
	if pending != 1 {
		t.Fatalf("pending recalculation jobs after input change = %d, want 1", pending)
	}
	runJobs(t, ctx, queue, worker)
	var items int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_provider_compensation_items i JOIN fleet_partner_payroll_periods p ON p.id=i.payroll_period_id
		WHERE i.payroll_period_id=$1 AND i.calculation_version=p.calculation_version`, periodID).Scan(&items)
	if items != 2 {
		t.Fatalf("current calculation items = %d, want 2 after recalculation", items)
	}
}

// runJobs claims and executes every due job once through the real worker.
func runJobs(t *testing.T, ctx context.Context, queue *jobs.Queue, worker *jobs.Worker) {
	t.Helper()
	for i := 0; i < 3; i++ {
		worker.RunOnce(ctx)
	}
}
