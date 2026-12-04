package integration_test

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// TestSection66_FIN001_InvoiceTotalsExactAndIssuedSnapshotImmutable: several
// lines with tax are totalled in exact integer minor units, the issued
// invoice is frozen in an append-only snapshot, the issued invoice cannot be
// edited, and credit notes reduce the receivable exactly (never below zero).
func TestSection66_FIN001_InvoiceTotalsExactAndIssuedSnapshotImmutable(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: section2223Media{}, Wallet: &sectionPosting{}, Flags: financeopsmodels.Flags{Invoices: true, Receivables: true}})
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), "s66-fin1-approver"

	inv, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: time.Now().UTC().AddDate(0, 0, 14), Lines: []financeopsmodels.InvoiceLineInput{
		{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Linehaul", Quantity: 2, UnitAmountMinor: 1250, TaxAmountMinor: 375, TaxReference: "VAT-7.5"},
		{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Handling", Quantity: 1, UnitAmountMinor: 999},
		{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Pallets", Quantity: 3, UnitAmountMinor: 333, TaxAmountMinor: 50, TaxReference: "VAT-7.5"},
	}})
	if err != nil {
		t.Fatal(err)
	}
	const subtotal, tax, total = int64(2*1250 + 999 + 3*333), int64(375 + 50), int64(2*1250 + 999 + 3*333 + 375 + 50)
	if v64(inv, "subtotal_minor") != subtotal || v64(inv, "tax_total_minor") != tax || v64(inv, "total_minor") != total {
		t.Fatalf("totals = subtotal %d tax %d total %d, want %d %d %d", v64(inv, "subtotal_minor"), v64(inv, "tax_total_minor"), v64(inv, "total_minor"), subtotal, tax, total)
	}
	var lineSum, lineTax int64
	if err = pool.QueryRow(ctx, `SELECT sum(line_total_minor),sum(tax_amount_minor) FROM fleet_partner_invoice_lines WHERE invoice_id=$1`, inv["id"]).Scan(&lineSum, &lineTax); err != nil || lineSum != subtotal || lineTax != tax {
		t.Fatalf("line sums = %d/%d err=%v", lineSum, lineTax, err)
	}
	id := inv["id"].(string)
	if inv, err = svc.SubmitInvoice(ctx, scope, id, v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	if inv, err = svc.ApproveInvoice(ctx, approver, id, v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	if inv, err = svc.IssueInvoice(ctx, approver, id, v64(inv, "version")); err != nil || inv["status"] != "ISSUED" {
		t.Fatalf("issue = %v %v", inv["status"], err)
	}

	var snapshotID string
	var raw []byte
	if err = pool.QueryRow(ctx, `SELECT id,snapshot FROM fleet_partner_invoice_snapshots WHERE invoice_id=$1`, id).Scan(&snapshotID, &raw); err != nil {
		t.Fatalf("issued snapshot missing: %v", err)
	}
	var snap struct {
		Subtotal int64 `json:"subtotal_minor"`
		Tax      int64 `json:"tax_total_minor"`
		Total    int64 `json:"total_minor"`
		Lines    []struct {
			LineTotal int64 `json:"line_total_minor"`
		} `json:"lines"`
	}
	if err = json.Unmarshal(raw, &snap); err != nil || snap.Subtotal != subtotal || snap.Tax != tax || snap.Total != total || len(snap.Lines) != 3 {
		t.Fatalf("snapshot = %+v err=%v", snap, err)
	}
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_invoice_snapshots SET snapshot='{}'::jsonb WHERE id=$1`, snapshotID); err == nil {
		t.Fatal("issued invoice snapshot was mutable")
	}
	if _, err = pool.Exec(ctx, `DELETE FROM fleet_partner_invoice_snapshots WHERE id=$1`, snapshotID); err == nil {
		t.Fatal("issued invoice snapshot was deletable")
	}
	if _, err = svc.UpdateInvoice(ctx, scope, id, financeopsmodels.InvoiceInput{ExpectedVersion: v64(inv, "version"), CustomerID: customer, Currency: "NGN", DueDate: time.Now().Add(time.Hour), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: "x", Description: "x", Quantity: 1, UnitAmountMinor: 1}}}); err == nil {
		t.Fatal("an issued invoice was editable")
	}

	// Credits: exact integer reduction, append-only notes, no over-credit.
	if _, err = svc.CreditInvoice(ctx, scope, id, financeopsmodels.CreditNoteInput{AmountMinor: 923, Reason: "late delivery", ExpectedVersion: v64(inv, "version")}); err != nil {
		t.Fatal(err)
	}
	inv, _ = svc.GetInvoice(ctx, scope, id)
	if _, err = svc.CreditInvoice(ctx, scope, id, financeopsmodels.CreditNoteInput{AmountMinor: total - 923 + 1, Reason: "too much", ExpectedVersion: v64(inv, "version")}); err == nil {
		t.Fatal("an over-credit was accepted")
	}
	receivables, err := svc.ListReceivables(ctx, scope)
	if err != nil || len(receivables) != 1 || v64(receivables[0], "original_amount_minor") != total-923 || v64(receivables[0], "outstanding_amount_minor") != total-923 {
		t.Fatalf("receivable after credit = %+v err=%v", receivables, err)
	}
	var credited int64
	_ = pool.QueryRow(ctx, `SELECT COALESCE(sum(amount_minor),0) FROM fleet_partner_credit_notes WHERE invoice_id=$1`, id).Scan(&credited)
	if credited != 923 {
		t.Fatalf("credit notes total = %d, want 923", credited)
	}
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_credit_notes SET amount_minor=1 WHERE invoice_id=$1`, id); err == nil {
		t.Fatal("credit notes were mutable")
	}
	// The issued snapshot still reads the totals as issued.
	if err = pool.QueryRow(ctx, `SELECT snapshot FROM fleet_partner_invoice_snapshots WHERE id=$1`, snapshotID).Scan(&raw); err != nil {
		t.Fatal(err)
	}
	_ = json.Unmarshal(raw, &snap)
	if snap.Total != total {
		t.Fatalf("snapshot total after credit = %d, want the issued %d", snap.Total, total)
	}
}

// TestSection66_FIN002_DuplicatePaymentEventAllocatesOnce: the same Wallet
// payment event delivered twice in sequence and twice concurrently is
// applied to the receivable once: one payment row, one ledger entry, the
// amount counted once.
func TestSection66_FIN002_DuplicatePaymentEventAllocatesOnce(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: section2223Media{}, Wallet: &sectionPosting{}, Flags: financeopsmodels.Flags{Invoices: true, Receivables: true}})
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), "s66-fin2-approver"
	inv, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: time.Now().UTC().AddDate(0, 0, 14), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Run", Quantity: 1, UnitAmountMinor: 10000}}})
	if err != nil {
		t.Fatal(err)
	}
	id := inv["id"].(string)
	inv, _ = svc.SubmitInvoice(ctx, scope, id, v64(inv, "version"))
	inv, _ = svc.ApproveInvoice(ctx, approver, id, v64(inv, "version"))
	if _, err = svc.IssueInvoice(ctx, approver, id, v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	first := financeopsmodels.PaymentEvent{EventID: ids.New("pev"), OrganizationID: scope.OrganizationID, InvoiceID: id, PaymentReference: "pay-a", Currency: "NGN", AmountMinor: 4000, SourceVersion: 1}
	for i := 0; i < 2; i++ {
		if err = svc.ApplyPayment(ctx, first); err != nil {
			t.Fatalf("delivery %d: %v", i+1, err)
		}
	}
	second := financeopsmodels.PaymentEvent{EventID: ids.New("pev"), OrganizationID: scope.OrganizationID, InvoiceID: id, PaymentReference: "pay-b", Currency: "NGN", AmountMinor: 2500, SourceVersion: 2}
	var wg sync.WaitGroup
	errs := make(chan error, 4)
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			errs <- svc.ApplyPayment(ctx, second)
		}()
	}
	wg.Wait()
	close(errs)
	for e := range errs {
		if e != nil {
			t.Fatalf("concurrent duplicate delivery: %v", e)
		}
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_receivable_payment_history WHERE organization_id=$1`, scope.OrganizationID); n != 2 {
		t.Fatalf("payment rows = %d, want 2 (one per distinct event)", n)
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_receivable_ledger_entries l JOIN fleet_partner_receivable_entries r ON r.id=l.receivable_id WHERE r.invoice_id=$1 AND l.entry_type='PAYMENT_RECEIVED'`, id); n != 2 {
		t.Fatalf("payment ledger entries = %d, want 2", n)
	}
	receivables, err := svc.ListReceivables(ctx, scope)
	if err != nil || len(receivables) != 1 || v64(receivables[0], "paid_amount_minor") != 6500 || v64(receivables[0], "outstanding_amount_minor") != 3500 {
		t.Fatalf("receivable = %+v err=%v", receivables, err)
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='receivable.payment_applied.v1'`, scope.OrganizationID); n != 2 {
		t.Fatalf("payment_applied events = %d, want 2", n)
	}
}

// s66eWallet is a key-idempotent money authority. A key in crash accepts the
// allocation and then the call is lost (outcome unknown, read-back down), as
// when a worker dies between Wallet accepting and Fleet recording it.
type s66eWallet struct {
	mu      sync.Mutex
	submits map[string]int
	ledger  map[string]int64
	crash   map[string]bool
}

func (*s66eWallet) Configured(string) bool { return true }
func (w *s66eWallet) Submit(_ context.Context, _ platformclients.CallMeta, r financeopsmodels.PostingRequest) (financeopsmodels.PostingOutcome, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.submits[r.IdempotencyKey]++
	if _, ok := w.ledger[r.IdempotencyKey]; !ok {
		w.ledger[r.IdempotencyKey] = r.AmountMinor
	}
	if w.crash[r.IdempotencyKey] {
		return financeopsmodels.PostingOutcome{}, &platformclients.Error{Service: "wallet-test", Outcome: platformclients.OutcomeUnknown}
	}
	return financeopsmodels.PostingOutcome{Reference: "wal-" + r.IdempotencyKey, Status: "POSTED", SourceVersion: 1}, nil
}
func (w *s66eWallet) ReadByKey(_ context.Context, _ platformclients.CallMeta, r financeopsmodels.PostingRequest) (financeopsmodels.PostingOutcome, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.crash[r.IdempotencyKey] {
		return financeopsmodels.PostingOutcome{}, errors.New("wallet read-back unavailable")
	}
	return financeopsmodels.PostingOutcome{Reference: "wal-" + r.IdempotencyKey, Status: "POSTED", SourceVersion: 1}, nil
}

// TestSection66_FIN004_PayrollAllocationWorkerRestartAllocatesEachEntryOnce:
// an approved payroll with three entries is allocated by the durable
// payroll-allocation jobs. The batch dies part-way (one allocation reaches
// Wallet but the outcome is lost); a restarted worker finishes the batch.
// Every entry is allocated exactly once under one key, an entry already
// confirmed is never resubmitted, the period posts once with every entry
// linked to its allocation, and a later replay or manual post adds nothing.
func TestSection66_FIN004_PayrollAllocationWorkerRestartAllocatesEachEntryOnce(t *testing.T) {
	pool := testPool(t)
	scope, branch, _ := section2223Scope(t, pool)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)
	wallet := &s66eWallet{submits: map[string]int{}, ledger: map[string]int64{}, crash: map[string]bool{}}
	svc := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Wallet: wallet, Queue: queue, Flags: financeopsmodels.Flags{Compensation: true, Payroll: true, Posting: true, Workers: true}})
	approver := scope
	approver.ActorID, approver.OrganizationUserID = "usr_s66_fin4", "usr_s66_fin4"
	for i := 0; i < 3; i++ {
		membership, _ := seedCompletedAssignment(t, pool, scope, branch)
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_provider_subwallet_links(provider_membership_id,organization_id,wallet_account_id,status,provider_id,provider_service,currency,freshness_state)SELECT id,organization_id,'subwallet-'||id,'ACTIVE',provider_id,'driver-dispatch-delivery-service','NGN','CURRENT' FROM fleet_partner_organization_provider_memberships WHERE id=$1`, membership); err != nil {
			t.Fatal(err)
		}
	}
	rule, err := svc.CreateCompensationRule(ctx, scope, financeopsmodels.CompensationRuleInput{Name: "Per job", RuleType: "PER_JOB", Currency: "NGN", CalculationConfiguration: json.RawMessage(`{"amountMinor":700}`), EffectiveFrom: time.Now().UTC().AddDate(0, 0, -7)})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CompensationRuleCommand(ctx, approver, rule["id"].(string), "approve", v64(rule, "version")); err != nil {
		t.Fatal(err)
	}
	period, err := svc.CreatePayrollPeriod(ctx, scope, financeopsmodels.PayrollPeriodInput{BranchID: branch, Currency: "NGN", PeriodStart: time.Now().UTC().AddDate(0, 0, -1), PeriodEnd: time.Now().UTC().AddDate(0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	pid := period["id"].(string)
	if period, err = svc.CalculatePayroll(ctx, scope, pid, v64(period, "version")); err != nil {
		t.Fatal(err)
	}
	if period, err = svc.ApprovePayroll(ctx, approver, pid, v64(period, "version")); err != nil {
		t.Fatal(err)
	}
	rows, err := pool.Query(ctx, `SELECT id FROM fleet_partner_provider_compensation_items WHERE payroll_period_id=$1 AND status='APPROVED' ORDER BY id`, pid)
	if err != nil {
		t.Fatal(err)
	}
	var items []string
	for rows.Next() {
		var id string
		_ = rows.Scan(&id)
		items = append(items, id)
	}
	rows.Close()
	if len(items) != 3 {
		t.Fatalf("approved payroll items = %d, want 3", len(items))
	}
	crashed := financeopsusecases.PayrollItemPostingKey(items[1])
	wallet.mu.Lock()
	wallet.crash[crashed] = true
	wallet.mu.Unlock()

	if err = svc.EnqueuePayrollAllocations(ctx, scope.OrganizationID, pid); err != nil {
		t.Fatal(err)
	}
	// Give this period's jobs precedence over unrelated jobs left in the
	// shared test database, so each worker pass reaches them.
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_jobs SET priority=1000 WHERE organization_id=$1 AND job_type='SECTION22_PAYROLL_ALLOCATION'`, scope.OrganizationID); err != nil {
		t.Fatal(err)
	}
	run := func(owner string) {
		t.Helper()
		worker := &jobs.Worker{Queue: queue, Metrics: observability.NewMetrics(), Owner: owner, LeaseDuration: time.Minute, HeartbeatInterval: 10 * time.Second, PollInterval: time.Hour, BatchSize: 10}
		svc.RegisterWorkers(worker)
		for i := 0; i < 5; i++ {
			worker.RunOnce(ctx)
		}
	}
	run("s66-fin4-worker-a")

	var status string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_payroll_periods WHERE id=$1`, pid).Scan(&status)
	if status == "POSTED" {
		t.Fatal("the period posted although one allocation's outcome was lost")
	}
	var itemStatus string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_provider_compensation_items WHERE id=$1`, items[1]).Scan(&itemStatus)
	if itemStatus == "POSTED" {
		t.Fatal("an item whose allocation outcome was lost was marked posted")
	}

	// The worker restarts; Wallet is reachable again. The interrupted job is
	// due and is picked up by the new worker.
	wallet.mu.Lock()
	delete(wallet.crash, crashed)
	wallet.mu.Unlock()
	if _, err = pool.Exec(ctx, `UPDATE fleet_partner_jobs SET scheduled_at=now(),next_attempt_at=now() WHERE organization_id=$1 AND job_type='SECTION22_PAYROLL_ALLOCATION' AND status='RETRY_SCHEDULED'`, scope.OrganizationID); err != nil {
		t.Fatal(err)
	}
	run("s66-fin4-worker-b")

	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_payroll_periods WHERE id=$1`, pid).Scan(&status)
	if status != "POSTED" {
		t.Fatalf("period after the restarted worker = %s, want POSTED", status)
	}
	assertOnce := func(stage string) {
		t.Helper()
		wallet.mu.Lock()
		defer wallet.mu.Unlock()
		if len(wallet.ledger) != 3 {
			t.Fatalf("%s: Wallet allocations = %d, want 3", stage, len(wallet.ledger))
		}
		var sum int64
		for _, item := range items {
			key := financeopsusecases.PayrollItemPostingKey(item)
			amount, ok := wallet.ledger[key]
			if !ok {
				t.Fatalf("%s: item %s was never allocated", stage, item)
			}
			sum += amount
			want := 1
			if key == crashed {
				want = 2 // resubmitted once, under the same key, after the lost outcome
			}
			if wallet.submits[key] != want {
				t.Fatalf("%s: submissions for %s = %d, want %d", stage, item, wallet.submits[key], want)
			}
		}
		if sum != 3*700 {
			t.Fatalf("%s: allocated %d, want %d", stage, sum, 3*700)
		}
		if n := countRows(t, pool, `SELECT count(*) FROM (SELECT record_id FROM fleet_partner_financial_posting_operations WHERE organization_id=$1 AND record_type='PAYROLL_ITEM' GROUP BY record_id HAVING count(*)<>1) d`, scope.OrganizationID); n != 0 {
			t.Fatalf("%s: items with other than one posting operation = %d", stage, n)
		}
		if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_provider_compensation_items WHERE payroll_period_id=$1 AND status='POSTED'`, pid); n != 3 {
			t.Fatalf("%s: posted items = %d, want 3", stage, n)
		}
		if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_payroll_entries WHERE payroll_period_id=$1 AND (status<>'POSTED' OR allocation_command_id IS NULL)`, pid); n != 0 {
			t.Fatalf("%s: payroll entries not posted and linked to their allocation = %d", stage, n)
		}
		if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='payroll_period.posted.v1'`, pid); n != 1 {
			t.Fatalf("%s: payroll_period.posted events = %d, want 1", stage, n)
		}
	}
	assertOnce("after restart")

	// A later replay (re-enqueue, another worker pass, a manual post) adds
	// no allocation.
	if err = svc.EnqueuePayrollAllocations(ctx, scope.OrganizationID, pid); err != nil {
		t.Fatal(err)
	}
	run("s66-fin4-worker-c")
	current, _ := svc.GetPayrollPeriod(ctx, scope, pid)
	if _, err = svc.PostPayroll(ctx, approver, pid, "s66-fin4-manual", v64(current, "version")); err == nil {
		t.Fatal("a manual post of an already posted period succeeded")
	}
	assertOnce("after replay")
}
