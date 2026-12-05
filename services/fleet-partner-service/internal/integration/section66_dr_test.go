package integration_test

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/repositories"
	financeusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/usecases"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// s66ePgTool finds a PostgreSQL client binary: FLEET_PARTNER_PG_BIN_DIR, then
// PATH, then the standard Windows install location. "" when absent.
func s66ePgTool(name string) string {
	exe := name
	if runtime.GOOS == "windows" {
		exe += ".exe"
	}
	if dir := os.Getenv("FLEET_PARTNER_PG_BIN_DIR"); dir != "" {
		if p := filepath.Join(dir, exe); s66eFileExists(p) {
			return p
		}
	}
	if p, err := exec.LookPath(name); err == nil {
		return p
	}
	if runtime.GOOS == "windows" {
		matches, _ := filepath.Glob(filepath.Join(`C:\Program Files\PostgreSQL`, "*", "bin", exe))
		if len(matches) > 0 {
			return matches[len(matches)-1]
		}
	}
	return ""
}

func s66eFileExists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

// s66eBackupTools returns runners for pg_dump and pg_restore whose client
// version matches the server. A pg_dump/pg_restore newer than the server
// emits settings the server does not know (pg_restore 17+ sends
// "SET transaction_timeout", which a PostgreSQL 16 server rejects), so the
// tools inside the database container are preferred when
// FLEET_PARTNER_BACKUP_DOCKER_CONTAINER names one; an explicit
// FLEET_PARTNER_PG_BIN_DIR still wins. The dump travels over stdout/stdin so
// the file lives on the host either way. ok is false when no tool is found.
func s66eBackupTools() (dump func(dbURL, file string) ([]byte, error), restore func(dbURL, file string) ([]byte, error), ok bool) {
	container := os.Getenv("FLEET_PARTNER_BACKUP_DOCKER_CONTAINER")
	if os.Getenv("FLEET_PARTNER_PG_BIN_DIR") == "" && container != "" {
		if _, err := exec.LookPath("docker"); err == nil {
			dump = func(dbURL, file string) ([]byte, error) {
				out, err := os.Create(file)
				if err != nil {
					return nil, err
				}
				defer out.Close()
				var stderr strings.Builder
				cmd := exec.Command("docker", "exec", "-i", container, "pg_dump", "-Fc", "--no-owner", "--no-privileges", "-d", dbURL)
				cmd.Stdout, cmd.Stderr = out, &stderr
				err = cmd.Run()
				return []byte(stderr.String()), err
			}
			restore = func(dbURL, file string) ([]byte, error) {
				in, err := os.Open(file)
				if err != nil {
					return nil, err
				}
				defer in.Close()
				cmd := exec.Command("docker", "exec", "-i", container, "pg_restore", "--no-owner", "--no-privileges", "--exit-on-error", "-d", dbURL)
				cmd.Stdin = in
				return cmd.CombinedOutput()
			}
			return dump, restore, true
		}
	}
	pgDump, pgRestore := s66ePgTool("pg_dump"), s66ePgTool("pg_restore")
	if pgDump == "" || pgRestore == "" {
		return nil, nil, false
	}
	dump = func(dbURL, file string) ([]byte, error) {
		return exec.Command(pgDump, "-Fc", "--no-owner", "--no-privileges", "-f", file, "-d", dbURL).CombinedOutput()
	}
	restore = func(dbURL, file string) ([]byte, error) {
		return exec.Command(pgRestore, "--no-owner", "--no-privileges", "--exit-on-error", "-d", dbURL, file).CombinedOutput()
	}
	return dump, restore, true
}

// TestSection66_DR002_EventReplayAfterRestoreConverges is the module part of
// DR-001 and DR-002. It takes a real logical backup (pg_dump) of the test
// database, restores it into a new disposable database (pg_restore), checks
// the restored outbox, inbox and jobs, then replays every source event from
// a cursor before the backup point (events the restore kept and events it
// lost, some delivered twice) into the restored database. The restored
// projections converge on the source's without duplicate financial effects:
// one payment allocation per payment event, one wallet projection version
// per event, one job per dedupe key.
func TestSection66_DR002_EventReplayAfterRestoreConverges(t *testing.T) {
	pgDump, pgRestore, haveTools := s66eBackupTools()
	if !haveTools {
		t.Skip("pg_dump/pg_restore not found (set FLEET_PARTNER_PG_BIN_DIR); skipping the native backup/restore replay test")
	}
	source := testPool(t)
	ctx := context.Background()
	sourceURL := os.Getenv("FLEET_PARTNER_TEST_DATABASE_URL")

	type world struct {
		ops     *financeopsusecases.Service
		finance *financeusecases.Service
		queue   *jobs.Queue
	}
	build := func(pool *pgxpool.Pool) world {
		publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
		return world{
			ops:     financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: publisher, Media: section2223Media{}, Wallet: &sectionPosting{}, Flags: financeopsmodels.Flags{Invoices: true, Receivables: true}}),
			finance: financeusecases.NewService(financerepos.NewRepository(pool), nil, publisher),
			queue:   jobs.NewQueue(pool),
		}
	}
	src := build(source)
	scope, branch, customer := section2223Scope(t, source)
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), "s66-dr-approver"
	inv, err := src.ops.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: time.Now().UTC().AddDate(0, 0, 14), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Run", Quantity: 1, UnitAmountMinor: 9000}}})
	if err != nil {
		t.Fatal(err)
	}
	invoiceID := inv["id"].(string)
	inv, _ = src.ops.SubmitInvoice(ctx, scope, invoiceID, v64(inv, "version"))
	inv, _ = src.ops.ApproveInvoice(ctx, approver, invoiceID, v64(inv, "version"))
	if _, err = src.ops.IssueInvoice(ctx, approver, invoiceID, v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	payments := []financeopsmodels.PaymentEvent{
		{EventID: ids.New("pev"), OrganizationID: scope.OrganizationID, InvoiceID: invoiceID, PaymentReference: "dr-pay-1", Currency: "NGN", AmountMinor: 3000, SourceVersion: 1},
		{EventID: ids.New("pev"), OrganizationID: scope.OrganizationID, InvoiceID: invoiceID, PaymentReference: "dr-pay-2", Currency: "NGN", AmountMinor: 2000, SourceVersion: 2},
	}
	walletRef := "dr-" + ids.New("winv")
	walletEvent := func(version int64, status string) []byte {
		raw, _ := json.Marshal(events.Envelope{EventID: fmt.Sprintf("%s-v%d", walletRef, version), EventType: "wallet.invoice.created.v1", SchemaVersion: 1, AggregateType: "INVOICE", AggregateID: walletRef, AggregateVersion: version, OrganizationID: scope.OrganizationID, CorrelationID: "dr", OccurredAt: time.Now().UTC(), Producer: "payment-wallet-service", Payload: json.RawMessage(fmt.Sprintf(`{"invoiceId":%q,"status":%q,"amountMinor":1000,"currency":"NGN"}`, walletRef, status))})
		return raw
	}
	walletEvents := [][]byte{walletEvent(1, "OPEN"), walletEvent(2, "PAID")}
	enqueueProbe := func(w world, pool *pgxpool.Pool) string {
		id, err := w.queue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: scope.OrganizationID, JobType: "dr_replay_probe", DedupeKey: "dr-probe:" + invoiceID, MaxAttempts: 3})
		if err != nil {
			t.Fatal(err)
		}
		return id
	}

	// Before the backup point: the first payment, the first wallet event, a job.
	if err = src.ops.ApplyPayment(ctx, payments[0]); err != nil {
		t.Fatal(err)
	}
	if _, err = src.finance.IngestWalletEvent(ctx, walletEvents[0]); err != nil {
		t.Fatal(err)
	}
	probeID := enqueueProbe(src, source)

	// Real logical backup.
	dump := filepath.Join(t.TempDir(), "s66-dr.dump")
	if out, err := pgDump(sourceURL, dump); err != nil {
		t.Fatalf("pg_dump: %v: %s", err, out)
	}

	// After the backup point (lost by the restore): the second payment and
	// the second wallet event.
	if err = src.ops.ApplyPayment(ctx, payments[1]); err != nil {
		t.Fatal(err)
	}
	if _, err = src.finance.IngestWalletEvent(ctx, walletEvents[1]); err != nil {
		t.Fatal(err)
	}

	// Restore into a new disposable database.
	parsed, err := url.Parse(sourceURL)
	if err != nil {
		t.Fatal(err)
	}
	restoredName := strings.ToLower(strings.TrimPrefix(parsed.Path, "/")) + "_dr_" + time.Now().UTC().Format("150405") + strings.ToLower(ids.New("r")[2:8])
	if _, err = source.Exec(ctx, `CREATE DATABASE `+restoredName); err != nil {
		t.Fatalf("create disposable restore database: %v", err)
	}
	t.Cleanup(func() {
		_, _ = source.Exec(context.Background(), `DROP DATABASE IF EXISTS `+restoredName+` WITH (FORCE)`)
	})
	restoredURL := *parsed
	restoredURL.Path = "/" + restoredName
	if out, err := pgRestore(restoredURL.String(), dump); err != nil {
		t.Fatalf("pg_restore: %v: %s", err, out)
	}
	restored, err := database.NewPool(ctx, restoredURL.String(), database.PoolOptions{MaxConns: 5})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(restored.Close)
	dst := build(restored)

	// The restored database is at the backup point: migrations, the inbox
	// entry, the outbox events and the job survived; the lost events are absent.
	var srcTip, dstTip string
	_ = source.QueryRow(ctx, `SELECT max(version) FROM fleet_partner_schema_migrations`).Scan(&srcTip)
	_ = restored.QueryRow(ctx, `SELECT max(version) FROM fleet_partner_schema_migrations`).Scan(&dstTip)
	if srcTip == "" || srcTip != dstTip {
		t.Fatalf("restored migration tip = %q, source %q", dstTip, srcTip)
	}
	if n := countRows(t, restored, `SELECT count(*) FROM fleet_partner_jobs WHERE id=$1`, probeID); n != 1 {
		t.Fatalf("restored job rows = %d, want 1", n)
	}
	if n := countRows(t, restored, `SELECT count(*) FROM fleet_partner_receivable_payment_history WHERE organization_id=$1`, scope.OrganizationID); n != 1 {
		t.Fatalf("restored payment rows = %d, want the 1 before the backup point", n)
	}
	if n := countRows(t, restored, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='receivable.payment_applied.v1'`, scope.OrganizationID); n != 1 {
		t.Fatalf("restored payment_applied outbox events = %d, want 1", n)
	}

	// Replay from a cursor before the backup point: every event, the lost
	// ones twice.
	for _, p := range []financeopsmodels.PaymentEvent{payments[0], payments[1], payments[1], payments[0]} {
		if err = dst.ops.ApplyPayment(ctx, p); err != nil {
			t.Fatalf("replay payment %s: %v", p.EventID, err)
		}
	}
	for _, raw := range [][]byte{walletEvents[0], walletEvents[1], walletEvents[1]} {
		if _, err = dst.finance.IngestWalletEvent(ctx, raw); err != nil {
			t.Fatalf("replay wallet event: %v", err)
		}
	}
	if again := enqueueProbe(dst, restored); again != probeID {
		t.Fatalf("replayed job enqueue created %s, want the restored %s", again, probeID)
	}

	// Converged: the restored projections equal the source's, with no
	// duplicate financial effect.
	type receivableState struct {
		paid, outstanding int64
		status            string
		payments, ledger  int
		applied           int
		projection        string
		projectionVersion int64
	}
	read := func(pool *pgxpool.Pool) receivableState {
		var s receivableState
		if err := pool.QueryRow(ctx, `SELECT paid_amount_minor,outstanding_amount_minor,status FROM fleet_partner_receivable_entries WHERE organization_id=$1 AND invoice_id=$2`, scope.OrganizationID, invoiceID).Scan(&s.paid, &s.outstanding, &s.status); err != nil {
			t.Fatal(err)
		}
		s.payments = countRows(t, pool, `SELECT count(*) FROM fleet_partner_receivable_payment_history WHERE organization_id=$1`, scope.OrganizationID)
		s.ledger = countRows(t, pool, `SELECT count(*) FROM fleet_partner_receivable_ledger_entries WHERE organization_id=$1 AND entry_type='PAYMENT_RECEIVED'`, scope.OrganizationID)
		s.applied = countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='receivable.payment_applied.v1'`, scope.OrganizationID)
		if err := pool.QueryRow(ctx, `SELECT safe_status,source_version FROM fleet_partner_finance_projections WHERE organization_id=$1 AND wallet_reference=$2`, scope.OrganizationID, walletRef).Scan(&s.projection, &s.projectionVersion); err != nil {
			t.Fatal(err)
		}
		return s
	}
	want, got := read(source), read(restored)
	if want != got {
		t.Fatalf("restored state after replay = %+v, source = %+v", got, want)
	}
	if got.paid != 5000 || got.outstanding != 4000 || got.payments != 2 || got.ledger != 2 || got.applied != 2 || got.projection != "PAID" || got.projectionVersion != 2 {
		t.Fatalf("converged state = %+v, want exactly two allocations totalling 5000 and the wallet projection at version 2", got)
	}
}
