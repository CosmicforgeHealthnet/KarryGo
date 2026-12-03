package integration_test

import (
	"context"
	"crypto/rand"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	integrationsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/retentionexec"
	"errors"
)

// TestW5IdempotencyEncryptionAndBackfill covers spec 57.7 and 64.4: replay
// bodies are sealed at rest under the configured key id and replay
// unchanged, the resource a command touched is recorded, legacy plaintext
// rows and legacy single-key webhook secrets stay readable, and the
// backfill seals them (and re-wraps values under a retired key) idempotently.
func TestW5IdempotencyEncryptionAndBackfill(t *testing.T) {
	pool := testPool(t)
	scope, _, _ := section2223Scope(t, pool)
	ctx := context.Background()
	org := scope.OrganizationID

	// Legacy rows written before field encryption was configured.
	store := idempotency.NewStore(pool, time.Hour)
	if _, err := store.Begin(ctx, org, "POST /fleet-partner/v1/exports", "legacy-key", "fp"); err != nil {
		t.Fatal(err)
	}
	if err := store.Complete(ctx, org, "POST /fleet-partner/v1/exports", "legacy-key", 202, []byte(`{"data":{"id":"exp_legacy"}}`)); err != nil {
		t.Fatal(err)
	}
	legacyKey := make([]byte, 32)
	_, _ = rand.Read(legacyKey)
	legacyCipher, err := integrationsmodels.EncryptSecret(legacyKey, "whsec_legacy")
	if err != nil {
		t.Fatal(err)
	}
	webhook := ids.New("whs")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_webhook_subscriptions(id,organization_id,endpoint_url,event_types,secret_ciphertext,created_by)VALUES($1,$2,'https://example.com/h',ARRAY['order.created'],$3,'seed')`, webhook, org, legacyCipher); err != nil {
		t.Fatal(err)
	}

	envelope := w5FieldKey(t)
	// New writes are sealed and replay transparently.
	if _, err := store.Begin(ctx, org, "POST /fleet-partner/v1/exports", "new-key", "fp2"); err != nil {
		t.Fatal(err)
	}
	if err := store.Complete(ctx, org, "POST /fleet-partner/v1/exports", "new-key", 202, []byte(`{"data":{"id":"exp_new","email":"a@b.c"}}`)); err != nil {
		t.Fatal(err)
	}
	var raw []byte
	var resourceType, resourceID string
	if err := pool.QueryRow(ctx, `SELECT response_body, COALESCE(resource_type,''), COALESCE(resource_id,'') FROM fleet_partner_idempotency_keys WHERE organization_id=$1 AND idempotency_key='new-key'`, org).Scan(&raw, &resourceType, &resourceID); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(string(raw), "fce1.w5test.") || strings.Contains(string(raw), "a@b.c") {
		t.Fatalf("replay body not sealed: %q", raw)
	}
	if resourceType != "exports" || resourceID != "exp_new" {
		t.Fatalf("resource = %q %q", resourceType, resourceID)
	}
	replay, err := store.Begin(ctx, org, "POST /fleet-partner/v1/exports", "new-key", "fp2")
	if err != nil || replay == nil || !strings.Contains(string(replay.ResponseBody), "a@b.c") {
		t.Fatalf("sealed replay = %v %v", replay, err)
	}
	legacyReplay, err := store.Begin(ctx, org, "POST /fleet-partner/v1/exports", "legacy-key", "fp")
	if err != nil || legacyReplay == nil || !strings.Contains(string(legacyReplay.ResponseBody), "exp_legacy") {
		t.Fatalf("legacy replay = %v %v", legacyReplay, err)
	}
	if secret, err := integrationsmodels.DecryptSecret(legacyKey, legacyCipher); err != nil || secret != "whsec_legacy" {
		t.Fatalf("legacy webhook secret unreadable: %v", err)
	}

	cfg := config.Config{WebhookSecretEncryptionKey: legacyKey}
	results, err := fieldcrypto.BackfillAll(ctx, pool, envelope, app.FieldEncryptionTargets(cfg), 50)
	if err != nil {
		t.Fatal(err)
	}
	if results["fleet_partner_idempotency_keys.response_body"].Sealed < 1 || results["fleet_partner_webhook_subscriptions.secret_ciphertext"].Sealed != 1 {
		t.Fatalf("backfill = %+v", results)
	}
	var cipher []byte
	_ = pool.QueryRow(ctx, `SELECT secret_ciphertext FROM fleet_partner_webhook_subscriptions WHERE id=$1`, webhook).Scan(&cipher)
	if secret, err := integrationsmodels.DecryptSecret(nil, cipher); err != nil || secret != "whsec_legacy" || !fieldcrypto.IsSealed(cipher) {
		t.Fatalf("backfilled webhook secret = %q %v", secret, err)
	}
	again, err := fieldcrypto.BackfillAll(ctx, pool, envelope, app.FieldEncryptionTargets(cfg), 50)
	if err != nil {
		t.Fatal(err)
	}
	for target, r := range again {
		if r.Sealed != 0 {
			t.Fatalf("second backfill rewrote %s: %+v", target, r)
		}
	}
	legacyReplay, err = store.Begin(ctx, org, "POST /fleet-partner/v1/exports", "legacy-key", "fp")
	if err != nil || legacyReplay == nil || !strings.Contains(string(legacyReplay.ResponseBody), "exp_legacy") {
		t.Fatalf("backfilled legacy replay = %v %v", legacyReplay, err)
	}
}

// TestW5RetentionEventsObligationsAndDeparture covers spec 56.4 and 64.5:
// an executed retention record emits retention_action.completed in its own
// transaction, an open claim keeps organization-scoped records, an
// unsettled invoice keeps a customer's records; and a departed provider's
// organization-held personal fields are minimised once retention allows,
// never while a legal hold covers them, and only once.
func TestW5RetentionEventsObligationsAndDeparture(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	org := scope.OrganizationID

	if blocker, err := retentionexec.OpenObligation(ctx, pool, org, "ORGANIZATION", org); err != nil || blocker != "" {
		t.Fatalf("no obligation expected: %q %v", blocker, err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_claims(id,organization_id,claim_type,currency,status)VALUES($1,$2,'CARGO','NGN','UNDER_REVIEW')`, ids.New("clm"), org); err != nil {
		t.Fatal(err)
	}
	if blocker, _ := retentionexec.OpenObligation(ctx, pool, org, "ORGANIZATION", org); !strings.Contains(blocker, "open claim") {
		t.Fatalf("open claim not a blocker: %q", blocker)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_invoices(id,organization_id,branch_id,customer_id,currency,due_date,status,issued_at,created_by)VALUES($1,$2,$3,$4,'NGN',current_date,'ISSUED',now(),'seed')`, ids.New("inv"), org, branch, customer); err != nil {
		t.Fatal(err)
	}
	if blocker, _ := retentionexec.OpenObligation(ctx, pool, org, "CUSTOMER", customer); !strings.Contains(blocker, "invoice") {
		t.Fatalf("unsettled invoice not a blocker: %q", blocker)
	}

	// The runner emits retention_action.completed with an executed record and
	// retention_action.failed for a failed one; the open claim above keeps
	// non-TEMPORARY organization-scoped records.
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	runRetention := func(class string, exec *w5Executor) {
		t.Helper()
		runner := retentionexec.NewRunner(pool, []retentionexec.ClassExecutor{exec}, w5NoHold{}, w5Days{}, nil, 10).WithEvents(publisher)
		run, err := retentionexec.NewStore(pool).CreateRun(ctx, pool, retentionexec.Run{OrganizationID: org, RetentionClass: class, Mode: retentionexec.ModeExecute, InitiatedBy: "test", IdempotencyKey: ids.New("k")})
		if err != nil {
			t.Fatal(err)
		}
		if _, err := runner.RunOnce(ctx, run.ID); err != nil {
			t.Fatal(err)
		}
	}
	countEvents := func(eventType, aggregate string) int {
		var n int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE event_type=$1 AND aggregate_id=$2`, eventType, aggregate).Scan(&n)
		return n
	}
	ok, failing, kept := ids.New("rec"), ids.New("rec"), ids.New("rec")
	runRetention("TEMPORARY", &w5Executor{class: "TEMPORARY", ids: []string{ok, failing}, fail: failing})
	if countEvents("retention_action.completed.v1", ok) != 1 || countEvents("retention_action.failed.v1", failing) != 1 {
		t.Fatal("retention action events missing")
	}
	runRetention("OPERATIONAL", &w5Executor{class: "OPERATIONAL", ids: []string{kept}})
	var outcome string
	_ = pool.QueryRow(ctx, `SELECT outcome FROM fleet_partner_retention_run_records WHERE record_id=$1`, kept).Scan(&outcome)
	if outcome != retentionexec.OutcomeSkippedActiveReference || countEvents("retention_action.completed.v1", kept) != 0 {
		t.Fatalf("open claim did not keep the record: %q", outcome)
	}

	// Provider departure minimisation.
	departed, recent, held := ids.New("mem"), ids.New("mem"), ids.New("mem")
	for id, removed := range map[string]string{departed: "now() - interval '400 days'", recent: "now() - interval '10 days'", held: "now() - interval '400 days'"} {
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status,removed_at)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'EXISTING_PROVIDER_LINKED','REMOVED',`+removed+`)`, id, org, ids.New("pro")); err != nil {
			t.Fatal(err)
		}
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_provider_invitations(id,organization_id,membership_id,provider_service,legal_name,email_normalized,phone_e164,invitation_token_hash,expires_at,created_by)VALUES($1,$2,$3,'driver-dispatch-delivery-service','Old Driver','old@example.com','+2348000000002',$4,now(),'seed')`, ids.New("pin"), org, id, ids.New("tok")); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_legal_holds(id,organization_id,scope_type,scope_reference,reason,created_by_actor_type,created_by_actor_id)VALUES($1,$2,'PROVIDER',$3,'Dispute','ORGANIZATION_USER','legal')`, ids.New("lgh"), org, held); err != nil {
		t.Fatal(err)
	}
	gov := app.NewGovernanceService(config.Config{}, pool, publisher, nil)
	res, err := gov.RunProviderDepartureMinimisation(ctx, 50)
	if err != nil || res.Minimised != 1 || res.SkippedLegalHold != 1 {
		t.Fatalf("departure pass = %+v %v", res, err)
	}
	email := func(membership string) string {
		var e string
		_ = pool.QueryRow(ctx, `SELECT email_normalized FROM fleet_partner_provider_invitations WHERE membership_id=$1`, membership).Scan(&e)
		return e
	}
	if strings.Contains(email(departed), "old@") || email(recent) != "old@example.com" || email(held) != "old@example.com" {
		t.Fatalf("minimisation: departed %q recent %q held %q", email(departed), email(recent), email(held))
	}
	var employee *string
	var minimisedAt *time.Time
	_ = pool.QueryRow(ctx, `SELECT employee_number, personal_data_minimised_at FROM fleet_partner_organization_provider_memberships WHERE id=$1`, departed).Scan(&employee, &minimisedAt)
	if minimisedAt == nil {
		t.Fatal("minimisation not recorded")
	}
	if again, err := gov.RunProviderDepartureMinimisation(ctx, 50); err != nil || again.Minimised != 0 {
		t.Fatalf("second pass minimised again: %+v %v", again, err)
	}
	var announced int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE event_type='provider.departure_data_minimised.v1' AND aggregate_id=$1`, departed).Scan(&announced)
	if announced != 1 {
		t.Fatalf("departure events = %d", announced)
	}
}

// w5Executor is a minimal retention ClassExecutor over synthetic records.
type w5Executor struct {
	class string
	ids   []string
	fail  string
	done  map[string]bool
}

func (e *w5Executor) Class() string { return e.class }
func (e *w5Executor) FindCandidates(context.Context, database.Querier, string, int) ([]retentionexec.Candidate, error) {
	var out []retentionexec.Candidate
	for _, id := range e.ids {
		if !e.done[id] {
			out = append(out, retentionexec.Candidate{RecordType: "w5_record", RecordID: id})
		}
	}
	return out, nil
}
func (e *w5Executor) ScopeForLegalHold(retentionexec.Candidate) (string, string) {
	return "ORGANIZATION", ""
}
func (e *w5Executor) EligibleSince(context.Context, database.Querier, retentionexec.Candidate) (time.Time, error) {
	return time.Now().Add(-1000 * 24 * time.Hour), nil
}
func (e *w5Executor) Preview(context.Context, database.Querier, retentionexec.Candidate) (string, string, error) {
	return retentionexec.OutcomeArchived, "preview", nil
}
func (e *w5Executor) Execute(_ context.Context, _ pgx.Tx, c retentionexec.Candidate) (string, string, error) {
	if c.RecordID == e.fail {
		return "", "", errors.New("synthetic failure")
	}
	if e.done == nil {
		e.done = map[string]bool{}
	}
	e.done[c.RecordID] = true
	return retentionexec.OutcomeArchived, "archived", nil
}

type w5NoHold struct{}

func (w5NoHold) IsUnderHold(context.Context, string, string, string) (bool, error) { return false, nil }

type w5Days struct{}

func (w5Days) EffectiveRetentionDays(context.Context, string, string) (int, error) { return 1, nil }
