package usecases

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

const (
	jobInvoiceOverdue      = "SECTION22_INVOICE_OVERDUE"
	jobReceivableReconcile = "SECTION22_RECEIVABLE_RECONCILE"
	jobExpensePosting      = "SECTION22_EXPENSE_POSTING"
	jobPostingReconcile    = "SECTION22_POSTING_RECONCILE"
	jobBudgetProjection    = "SECTION22_BUDGET_PROJECTION"
	jobClaimSync           = "SECTION22_CLAIM_SYNC"
	// W7 (Section 62.8/62.9) durable payroll jobs.
	jobPayrollCalculation = "SECTION22_PAYROLL_CALCULATION"
	jobPayrollAllocation  = "SECTION22_PAYROLL_ALLOCATION"
)

func (s *Service) RegisterWorkers(w *jobs.Worker) {
	if w == nil {
		return
	}
	w.Register(jobInvoiceOverdue, s.handleInvoiceOverdue)
	w.Register(jobReceivableReconcile, s.handlePostingReconcile)
	w.Register(jobExpensePosting, s.handleExpensePosting)
	w.Register(jobPostingReconcile, s.handlePostingReconcile)
	w.Register(jobBudgetProjection, s.handleBudgetProjection)
	w.Register(jobClaimSync, s.handleClaimSync)
	w.Register(jobPayrollCalculation, s.handlePayrollCalculation)
	w.Register(jobPayrollAllocation, s.handlePayrollAllocation)
}
func financeJobPayload(job jobs.Job) (map[string]string, error) {
	var v map[string]string
	if err := json.Unmarshal(job.Payload, &v); err != nil {
		return nil, err
	}
	if v["organizationId"] == "" || v["organizationId"] != job.OrganizationID {
		return nil, jobs.ErrTenantMismatch
	}
	return v, nil
}

// ScheduleMaintenance enqueues the per-organization finance jobs.
func (s *Service) ScheduleMaintenance(ctx context.Context) error {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	orgs, err := s.o.Store.ActiveOrganizations(ctx)
	if err != nil {
		return err
	}
	bucket := s.o.Now().UTC().Truncate(time.Minute).Format(time.RFC3339)
	for _, org := range orgs {
		// Section 62.10: invoice-overdue runs once per organization-local
		// day, at or after the configured local hour, keyed by that date.
		if localDate, due := s.overdueWindow(ctx, org); due {
			org := org
			if err := s.tx(ctx, func(tx pgx.Tx) error {
				_, err := s.o.Queue.Enqueue(ctx, tx, jobs.EnqueueRequest{OrganizationID: org, JobType: jobInvoiceOverdue,
					IdempotencyKey: jobInvoiceOverdue + ":" + org + ":" + localDate,
					DedupeKey:      jobInvoiceOverdue + ":" + localDate,
					Payload:        map[string]string{"organizationId": org, "localDate": localDate}, MaxAttempts: 8})
				return err
			}); err != nil {
				return err
			}
		}
		if s.o.Flags.Payroll {
			if err := s.schedulePayrollJobs(ctx, org); err != nil {
				return err
			}
		}
		for _, typ := range []string{jobReceivableReconcile, jobPostingReconcile, jobBudgetProjection, jobClaimSync} {
			org, typ := org, typ
			if err := s.tx(ctx, func(tx pgx.Tx) error {
				_, err := s.o.Queue.Enqueue(ctx, tx, jobs.EnqueueRequest{OrganizationID: org, JobType: typ, DedupeKey: typ + ":" + bucket, Payload: map[string]string{"organizationId": org}, MaxAttempts: 8})
				return err
			}); err != nil {
				return err
			}
		}
	}
	return nil
}

// overdueWindow reports the organization-local date and whether the daily
// overdue job is due now (local hour >= InvoiceOverdueLocalHour).
func (s *Service) overdueWindow(ctx context.Context, org string) (string, bool) {
	local := s.localNow(ctx, org)
	return local.Format("2006-01-02"), local.Hour() >= s.o.InvoiceOverdueLocalHour
}

func (s *Service) localNow(ctx context.Context, org string) time.Time {
	now := s.o.Now()
	tz, err := s.o.Store.OrganizationTimezone(ctx, org)
	if err != nil || tz == "" {
		return now.UTC()
	}
	location, err := time.LoadLocation(tz)
	if err != nil {
		return now.UTC()
	}
	return now.In(location)
}

// handleInvoiceOverdue marks the organization's receivables and issued
// invoices due before its local date OVERDUE and emits invoice.overdue for
// each invoice, in one transaction. Tenant-scoped: it never touches another
// organization's rows.
func (s *Service) handleInvoiceOverdue(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	org := v["organizationId"]
	localDate, err := time.Parse("2006-01-02", v["localDate"])
	if err != nil {
		localDate, _ = time.Parse("2006-01-02", s.localNow(ctx, org).Format("2006-01-02"))
	}
	return s.RunOrganizationOverdue(ctx, org, localDate, job.CorrelationID)
}

// RunOrganizationOverdue is the daily overdue pass for one organization
// (Section 62.10): receivables past the organization's local date become
// OVERDUE, and each issued or part-paid invoice among them moves through the
// Section 58.9 transition with status history, audit and invoice.overdue.
func (s *Service) RunOrganizationOverdue(ctx context.Context, org string, localDate time.Time, correlationID string) error {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	t := tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "section22-invoice-overdue-worker",
		CorrelationID: correlationID}
	return s.tx(ctx, func(tx pgx.Tx) error {
		changed, err := s.o.Store.MarkOrganizationOverdue(ctx, tx, org, localDate, 500)
		if err != nil {
			return err
		}
		for _, invoice := range changed {
			state, err := s.o.Store.LockInvoice(ctx, tx, org, invoice.InvoiceID)
			if err != nil {
				return err
			}
			next, err := models.NextInvoiceStatus(state.Status, "overdue")
			if err != nil {
				continue // moved on since it was selected
			}
			// Section 58.9: the same transition, status history and audit as
			// every other invoice status change.
			version, err := s.o.Store.SetInvoiceStatus(ctx, tx, org, invoice.InvoiceID, models.InvoiceStatusChange{
				PreviousStatus: state.Status, NewStatus: next, Command: "overdue", ActorType: string(t.ActorType), ActorID: t.ActorID,
			})
			if err != nil {
				return err
			}
			if err := s.record(ctx, tx, t, "invoice.overdue.v1", "invoice", invoice.InvoiceID, version,
				map[string]any{"invoiceId": invoice.InvoiceID, "status": next, "previousStatus": state.Status, "dueDate": invoice.DueDate.Format("2006-01-02"),
					"currency": invoice.Currency, "totalMinor": invoice.Total, "localDate": localDate.Format("2006-01-02")}); err != nil {
				return err
			}
		}
		return nil
	})
}
func (s *Service) handleExpensePosting(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	org, id := v["organizationId"], v["expenseId"]
	expense, err := s.o.Store.ExpenseState(ctx, nil, org, id, false)
	if err != nil {
		return err
	}
	status, currency, amount, version := expense.Status, expense.Currency, expense.Amount, expense.Version
	if status == "POSTED" || status == "REVERSED" {
		return nil
	}
	if status != "APPROVED" && status != "POSTING" {
		return errors.New("expense is not approved for posting")
	}
	key := "expense:" + id
	req := models.PostingRequest{OrganizationID: org, RecordType: "EXPENSE", RecordID: id, OperationType: "EXPENSE_POST", IdempotencyKey: key, AmountMinor: amount, Currency: currency, ExpectedVersion: version}
	t := tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "section22-expense-worker"}
	opID, confirmed, err := s.createPosting(ctx, t, req)
	if err != nil {
		return err
	}
	if !confirmed {
		if _, err = s.executePosting(ctx, t, opID, req); err != nil {
			return err
		}
	}
	// Section 61.8 (X3): the confirmed posting is the expense being paid.
	return s.tx(ctx, func(tx pgx.Tx) error {
		nv, posted, err := s.o.Store.MarkExpensePosted(ctx, tx, org, id, opID)
		if err != nil || !posted {
			return err
		}
		return s.record(ctx, tx, t, "expense.paid.v1", "expense", id, nv, map[string]any{"expenseId": id, "status": "POSTED", "currency": currency, "amountMinor": amount, "postingOperationId": opID})
	})
}
func (s *Service) handlePostingReconcile(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	if s.o.Wallet == nil {
		return errors.New("posting adapter is not configured")
	}
	// Managed work settlements are excluded: their delivery job owns their
	// reconciliation, because only it can move the instruction itself to
	// POSTED, and only it may resend after a read-back finds nothing.
	all, err := s.o.Store.DuePostingOperations(ctx, v["organizationId"], models.OperationManagedWorkSettlement)
	if err != nil {
		return err
	}
	t := tenant.Context{OrganizationID: v["organizationId"], ActorType: tenant.ActorTypeSystem, ActorID: "section22-reconciliation-worker"}
	for _, x := range all {
		if !s.o.Wallet.Configured(x.OperationType) {
			return errors.New("authoritative posting adapter is not configured for " + x.OperationType)
		}
		req := models.PostingRequest{OrganizationID: t.OrganizationID, RecordType: x.RecordType, RecordID: x.RecordID, OperationType: x.OperationType, IdempotencyKey: x.Key}
		out, err := s.o.Wallet.ReadByKey(ctx, operationMeta(t, x.Key), req)
		if err != nil {
			return err
		}
		if !models.PostingConfirmed(out.Status) {
			return errors.New("authoritative posting is not yet confirmed")
		}
		if err := s.o.Store.ConfirmPostingOperation(ctx, t.OrganizationID, x.ID, out.Reference, out.SourceVersion); err != nil {
			return err
		}
	}
	return nil
}
func (s *Service) handleBudgetProjection(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	return s.o.Store.ProjectBudgets(ctx, v["organizationId"])
}
func (s *Service) handleClaimSync(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	return s.o.Store.TouchOpenClaims(ctx, v["organizationId"])
}

func payrollSystemTenant(org, correlationID string) tenant.Context {
	return tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "section22-payroll-worker", CorrelationID: correlationID}
}

// payrollInputHash recomputes what a calculation of the period would produce
// right now, without persisting anything (read-only transaction, rolled back).
func (s *Service) payrollInputHash(ctx context.Context, org, periodID string) (string, models.PayrollState, error) {
	var hash string
	var period models.PayrollState
	errRollback := errors.New("payroll input hash: read only")
	err := s.tx(ctx, func(tx pgx.Tx) error {
		var err error
		period, err = s.o.Store.PayrollState(ctx, tx, org, periodID, false)
		if err != nil {
			return err
		}
		items, err := s.computePayrollItems(ctx, tx, org, periodID, period, period.CalculationVersion+1)
		if err != nil {
			return err
		}
		hash = models.PayrollCalculationHash(items)
		return errRollback
	})
	if errors.Is(err, errRollback) {
		err = nil
	}
	return hash, period, err
}

// EnqueuePayrollCalculation queues the durable calculation of a period keyed
// periodId:inputHash, so identical inputs never calculate twice and changed
// inputs always get a new job.
func (s *Service) EnqueuePayrollCalculation(ctx context.Context, org, periodID string) (string, error) {
	hash, period, err := s.payrollInputHash(ctx, org, periodID)
	if err != nil {
		return "", err
	}
	if models.PayrollFrozen(period.Status) {
		return "", nil
	}
	key := periodID + ":" + hash
	var jobID string
	err = s.tx(ctx, func(tx pgx.Tx) error {
		var e error
		jobID, e = s.o.Queue.Enqueue(ctx, tx, jobs.EnqueueRequest{OrganizationID: org, JobType: jobPayrollCalculation,
			DedupeKey: key, IdempotencyKey: jobPayrollCalculation + ":" + key,
			Payload: map[string]string{"organizationId": org, "payrollPeriodId": periodID, "inputHash": hash}, MaxAttempts: 8})
		return e
	})
	return jobID, err
}

// schedulePayrollJobs invalidates calculations whose inputs changed before
// approval (a new calculation job keyed by the new input hash) and queues one
// allocation job per approved, unposted compensation entry.
func (s *Service) schedulePayrollJobs(ctx context.Context, org string) error {
	calculated, err := s.o.Store.PayrollPeriodsByStatus(ctx, org, []string{"CALCULATED"})
	if err != nil {
		return err
	}
	for _, periodID := range calculated {
		current, _, err := s.payrollInputHash(ctx, org, periodID)
		if err != nil {
			return err
		}
		stored, err := s.o.Store.PayrollCalculationHash(ctx, nil, org, periodID)
		if err != nil {
			return err
		}
		if current != stored {
			if _, err := s.EnqueuePayrollCalculation(ctx, org, periodID); err != nil {
				return err
			}
		}
	}
	if !s.o.Flags.Posting {
		// Allocation moves money; it only runs where posting is enabled.
		return nil
	}
	approved, err := s.o.Store.PayrollPeriodsByStatus(ctx, org, []string{"APPROVED", "PARTIALLY_POSTED"})
	if err != nil {
		return err
	}
	for _, periodID := range approved {
		if err := s.EnqueuePayrollAllocations(ctx, org, periodID); err != nil {
			return err
		}
	}
	return nil
}

// EnqueuePayrollAllocations queues one allocation job per approved entry,
// deduplicated by entry while active; the job itself is idempotent by entry
// (item status and the Wallet key payroll-allocation:<entry>).
func (s *Service) EnqueuePayrollAllocations(ctx context.Context, org, periodID string) error {
	items, err := s.o.Store.PayrollItems(ctx, org, periodID, []string{"APPROVED"})
	if err != nil {
		return err
	}
	for _, item := range items {
		item := item
		if err := s.tx(ctx, func(tx pgx.Tx) error {
			_, e := s.o.Queue.Enqueue(ctx, tx, jobs.EnqueueRequest{OrganizationID: org, JobType: jobPayrollAllocation,
				DedupeKey: periodID + ":" + item.ID,
				Payload:   map[string]string{"organizationId": org, "payrollPeriodId": periodID, "itemId": item.ID}, MaxAttempts: 8,
				AuthoritativeReadbackRequired: true})
			return e
		}); err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) handlePayrollCalculation(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	org, periodID := v["organizationId"], v["payrollPeriodId"]
	current, period, err := s.payrollInputHash(ctx, org, periodID)
	if err != nil {
		return err
	}
	if models.PayrollFrozen(period.Status) {
		return nil
	}
	if current != v["inputHash"] {
		// Inputs moved since this job was queued: supersede it with a job for
		// the current inputs instead of calculating stale ones.
		_, err := s.EnqueuePayrollCalculation(ctx, org, periodID)
		return err
	}
	if stored, err := s.o.Store.PayrollCalculationHash(ctx, nil, org, periodID); err == nil && stored == current && period.Status == "CALCULATED" {
		return nil
	}
	_, err = s.CalculatePayroll(ctx, payrollSystemTenant(org, job.CorrelationID), periodID, period.Version)
	return err
}

func (s *Service) handlePayrollAllocation(ctx context.Context, job jobs.Job) error {
	v, err := financeJobPayload(job)
	if err != nil {
		return err
	}
	org, periodID, itemID := v["organizationId"], v["payrollPeriodId"], v["itemId"]
	period, err := s.o.Store.PayrollState(ctx, nil, org, periodID, false)
	if err != nil {
		return err
	}
	items, err := s.o.Store.PayrollItems(ctx, org, periodID, []string{"APPROVED", "POSTED"})
	if err != nil {
		return err
	}
	t := payrollSystemTenant(org, job.CorrelationID)
	allPosted := true
	for _, item := range items {
		if item.ID == itemID {
			if item.SubwalletID == "" || item.ProviderID == "" {
				return errors.New("provider sub-wallet provisioning is incomplete")
			}
			opID, err := s.postPayrollItem(ctx, t, periodID, period.Currency, PayrollItemPostingKey(item.ID), item)
			if err != nil {
				return err
			}
			// As PostPayroll does: the allocation that paid the provider links
			// back to the entry. "" means another path already posted it.
			if opID != "" {
				if err := s.o.Store.LinkPayrollEntryAllocation(ctx, org, periodID, item.MembershipID, opID); err != nil {
					return err
				}
			}
			continue
		}
		status, err := s.o.Store.CompensationItemStatus(ctx, org, item.ID)
		if err != nil {
			return err
		}
		allPosted = allPosted && status == "POSTED"
	}
	if !allPosted {
		return nil
	}
	return s.tx(ctx, func(tx pgx.Tx) error {
		nv, posted, err := s.o.Store.MarkPayrollPosted(ctx, tx, org, periodID, "")
		if err != nil || !posted {
			return err
		}
		// The same entry transition as PostPayroll, so a period posted by the
		// durable job is indistinguishable from one posted by hand.
		if err := s.o.Store.SetPayrollEntriesStatus(ctx, tx, org, periodID, "APPROVED", "POSTED"); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "payroll_period.posted.v1", "payroll_period", periodID, nv,
			map[string]any{"payrollPeriodId": periodID, "currency": period.Currency, "itemCount": len(items), "postedBy": "payroll-allocation-job"})
	})
}
