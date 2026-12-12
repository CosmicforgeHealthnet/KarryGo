package admincommands_test

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"

	"cosmicforge/logistics/services/partner-web-service/internal/features/admincommands"
	"cosmicforge/logistics/services/partner-web-service/internal/features/adminresources"
	"cosmicforge/logistics/services/partner-web-service/internal/features/partner/infra"
	"cosmicforge/logistics/services/partner-web-service/internal/features/partnerauth"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/admincontext"
	contextfixture "cosmicforge/logistics/shared/go/admincontext/testfixture"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	policyfixture "cosmicforge/logistics/shared/go/adminpolicy/testfixture"
)

const migrationsDir = "../../../migrations"

func lf(value string) string { return strings.ReplaceAll(value, "\r\n", "\n") }

// 011 must carry the shared owner context, read and command schemas verbatim.
func TestPartnerSecureAdminMigrationEmbedsSharedTemplatesVerbatim(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(migrationsDir, "011_partner_secure_admin.sql"))
	if err != nil {
		t.Fatal(err)
	}
	text := lf(string(raw))
	for name, schema := range map[string]string{"admincontext": admincontext.Schema, "adminowner": adminowner.Schema, "admincommand": admincommand.Schema} {
		schema = lf(schema)
		sum := sha256.Sum256([]byte(schema))
		if !strings.Contains(text, schema) || !strings.Contains(text, "-- shared-template-sha256: "+hex.EncodeToString(sum[:])+"\n") {
			t.Fatalf("011 drifted from shared/go/%s/schema.sql", name)
		}
	}
	if strings.Contains(strings.ToLower(text), "insert into admin_owner") {
		t.Fatal("011 seeds owner admin rows")
	}
}

func freshPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("API_GATEWAY_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("API_GATEWAY_TEST_DATABASE_URL unset: BLOCKED_BY_TEST_INFRASTRUCTURE")
	}
	ctx := context.Background()
	base, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	schema := "partner_admin_test_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err = base.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema + ",public"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		pool.Close()
		_, _ = base.Exec(ctx, "DROP SCHEMA "+schema+" CASCADE")
		base.Close()
	})
	files, err := filepath.Glob(filepath.Join(migrationsDir, "0*.sql"))
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(files)
	for _, file := range files {
		if strings.HasSuffix(file, "_down.sql") {
			continue
		}
		data, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = pool.Exec(ctx, strings.TrimPrefix(string(data), "\xef\xbb\xbf")); err != nil {
			t.Fatalf("migration %s: %v", filepath.Base(file), err)
		}
	}
	return pool
}

// TestPartnerSecureAdminSuspendReinstateAndRevokeThroughOwnerLedger drives the
// real owner command service: HQ reads partner accounts and key metadata (never
// a hash or contact detail), suspends a partner (sessions revoked, keys refused,
// prior status kept), reinstates it, and revokes one key for good. Every action
// needs an independent approval and a current version.
func TestPartnerSecureAdminSuspendReinstateAndRevokeThroughOwnerLedger(t *testing.T) {
	pool := freshPool(t)
	ctx := context.Background()
	// The image's migrate runner may re-apply 011: it must be a no-op.
	again, err := os.ReadFile(filepath.Join(migrationsDir, "011_partner_secure_admin.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, string(again)); err != nil {
		t.Fatalf("011 re-apply: %v", err)
	}
	partner, keyID := uuid.NewString(), uuid.NewString()
	raw := "kg_test_" + strings.Repeat("a", 40)
	hash, _ := bcrypt.GenerateFromPassword([]byte(raw), bcrypt.MinCost)
	for _, statement := range []struct {
		sql  string
		args []any
	}{
		{`INSERT INTO partner_accounts(id,business_name,business_email,status) VALUES($1,'Acme Logistics',$2,'active')`, []any{partner, partner + "@example.test"}},
		{`INSERT INTO partner_api_keys(id,partner_id,key_hash,key_prefix,environment,permissions) VALUES($1,$2,$3,$4,'live','{deliveries:write,deliveries:read}')`, []any{keyID, partner, string(hash), raw[:12]}},
		{`INSERT INTO partner_sessions(partner_id,token_hash,expires_at) VALUES($1,$2,now()+interval '1 hour')`, []any{partner, "session-" + partner}},
	} {
		if _, err := pool.Exec(ctx, statement.sql, statement.args...); err != nil {
			t.Fatal(err)
		}
	}

	read := func(kind, id string) adminowner.Resource {
		t.Helper()
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx)
		item, err := adminresources.Source().Read(ctx, tx, kind, id, true)
		if err != nil {
			t.Fatalf("read %s: %v", kind, err)
		}
		if err := adminowner.ValidateResource(item, adminowner.PartnerProfile().Definitions[kind], true); err != nil {
			t.Fatalf("%s projection outside its contract: %v %+v", kind, err, item)
		}
		return item
	}
	account := read("accounts", partner)
	if *account.Status != "ACTIVE" || account.Label == nil || *account.Label != "Acme Logistics" || *account.SourceVersion != 1 {
		t.Fatalf("account projection = %+v", account)
	}
	key := read("api-keys", keyID)
	for _, d := range key.Dimensions {
		if d.Value != nil && (strings.Contains(*d.Value, "$2") || *d.Value == raw) {
			t.Fatal("key secret material disclosed")
		}
	}

	scope := adminpolicy.Scope{Product: "karryam", Market: "TEST-MARKET", Zone: "TEST-ZONE", Organization: "test-org", Tenant: "test-tenant"}
	spec := admincommands.Spec()
	policy := policyfixture.New(t, scope, spec.Owner, spec.Capability, spec.Contract)
	for _, definition := range adminowner.PartnerProfile().Definitions {
		rule := policy.Document.Rules[0]
		rule.Capability, rule.Permission, rule.SourceContract = definition.Capability, definition.Capability, definition.SourceContract
		policy.Document.Rules = append(policy.Document.Rules, rule)
	}
	readRule := policy.Document.Rules[0]
	readRule.Capability, readRule.Permission = spec.ReadCapability, spec.ReadCapability
	policy.Document.Rules = append(policy.Document.Rules, readRule)
	policy.Sign(t)
	issuer := contextfixture.New(t, spec.Owner)
	contexts := &admincontext.Store{DB: pool, Authority: issuer.Authority, Reader: adminresources.Source()}
	svc := &admincommand.Service{Spec: spec, DB: pool, Policy: policy.Engine, Contexts: contexts, Executor: admincommands.Executor{}, WriteEnabled: true, ReadEnabled: true}
	actor := adminpolicy.Actor{Product: "karryam", Staff: "hq-staff-1", Roles: []string{"staff"}, Permissions: []string{spec.Capability, spec.ReadCapability}, Markets: []string{scope.Market}, Zones: []string{scope.Zone}, Organizations: []string{scope.Organization}, Tenants: []string{scope.Tenant}}
	enroll := func(kind, id string) {
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		binding, err := adminresources.Source().Binding(ctx, tx, kind, id)
		tx.Rollback(ctx)
		if err != nil {
			t.Fatal(err)
		}
		approval := issuer.Approval("partner-"+uuid.NewString(), kind, id, spec.Capability, binding, scope)
		approval.Capabilities = append(approval.Capabilities, spec.ReadCapability, adminowner.PartnerProfile().Definitions[kind].Capability)
		if err := contexts.Import(ctx, issuer.Sign(t, approval), time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	enroll("accounts", partner)
	enroll("api-keys", keyID)
	command := func(action, kind, id string, version int64, params map[string]string) admincommand.Command {
		c := admincommand.Command{ContractVersion: spec.Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, Action: action, ExpectedVersion: version, IdempotencyKey: uuid.NewString(), ReasonCode: "OPERATIONAL_REVIEW", Params: params, RequestedAt: time.Now().UTC().Add(-time.Second)}
		c.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: "hq-approver-1", IntentDigest: c.IntentDigest(actor.Staff, "case-1", scope), ApprovedAt: time.Now().UTC().Add(-time.Second)}
		return c
	}
	keys := infra.NewAPIKeyRepo(pool)
	var receipt admincommand.Receipt
	verify := func() error {
		_, err := partnerauth.VerifyAPIKey(ctx, keys, raw, time.Now())
		return err
	}
	if err := verify(); err != nil {
		t.Fatalf("active partner key refused: %v", err)
	}

	suspend := command("SUSPEND_PARTNER", "accounts", partner, 1, map[string]string{"reason": "SECURITY_INCIDENT"})
	noApproval := suspend
	noApproval.Approval = nil
	if _, err := svc.Execute(ctx, actor, "case-1", scope, noApproval); err == nil {
		t.Fatal("partner suspended without an approval")
	}
	selfApproved := command("SUSPEND_PARTNER", "accounts", partner, 1, map[string]string{"reason": "SECURITY_INCIDENT"})
	selfApproved.Approval.ApproverRef = actor.Staff
	if _, err := svc.Execute(ctx, actor, "case-1", scope, selfApproved); err == nil {
		t.Fatal("partner suspension approved by its executor")
	}
	if _, err := svc.Execute(ctx, actor, "case-1", scope, command("SUSPEND_PARTNER", "accounts", partner, 7, map[string]string{"reason": "ABUSE"})); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale version: %v", err)
	}
	receipt, err = svc.Execute(ctx, actor, "case-1", scope, suspend)
	if err != nil || receipt.ResultingState != "SUSPENDED" || receipt.PriorState != "ACTIVE" {
		t.Fatalf("suspend = %+v %v", receipt, err)
	}
	if err := verify(); err == nil {
		t.Fatal("suspended partner's key still authenticates")
	}
	var live int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM partner_sessions WHERE partner_id=$1 AND revoked_at IS NULL`, partner).Scan(&live); err != nil || live != 0 {
		t.Fatalf("live sessions after suspension: %d %v", live, err)
	}
	if got := read("accounts", partner); *got.Status != "SUSPENDED" || *got.SourceVersion != 2 {
		t.Fatalf("suspended projection = %+v", got)
	}
	if _, err := svc.Execute(ctx, actor, "case-1", scope, command("SUSPEND_PARTNER", "accounts", partner, 2, map[string]string{"reason": "ABUSE"})); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("second suspension: %v", err)
	}
	if receipt, err = svc.Execute(ctx, actor, "case-1", scope, command("REINSTATE_PARTNER", "accounts", partner, 2, nil)); err != nil || receipt.ResultingState != "ACTIVE" {
		t.Fatalf("reinstate = %+v %v", receipt, err)
	}
	if err := verify(); err != nil {
		t.Fatalf("reinstated partner key refused: %v", err)
	}

	// A suspension the platform did not make is not lifted by HQ.
	if _, err := pool.Exec(ctx, `UPDATE partner_accounts SET status='suspended' WHERE id=$1`, partner); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Execute(ctx, actor, "case-1", scope, command("REINSTATE_PARTNER", "accounts", partner, 4, nil)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("HQ reinstated a non-platform suspension: %v", err)
	}
	if _, err := pool.Exec(ctx, `UPDATE partner_accounts SET status='active' WHERE id=$1`, partner); err != nil {
		t.Fatal(err)
	}

	revoke := command("REVOKE_PARTNER_KEY", "api-keys", keyID, 1, map[string]string{"reason": "KEY_COMPROMISED"})
	if receipt, err = svc.Execute(ctx, actor, "case-1", scope, revoke); err != nil || receipt.ResultingState != "REVOKED" {
		t.Fatalf("revoke = %+v %v", receipt, err)
	}
	if replay, err := svc.Execute(ctx, actor, "case-1", scope, revoke); err != nil || replay.DecisionID != receipt.DecisionID {
		t.Fatalf("replay = %+v %v", replay, err)
	}
	if err := verify(); err == nil {
		t.Fatal("revoked key still authenticates")
	}
	if _, err := svc.Execute(ctx, actor, "case-1", scope, command("REVOKE_PARTNER_KEY", "api-keys", keyID, 2, map[string]string{"reason": "ABUSE"})); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("revoking a revoked key: %v", err)
	}
	var byPlatform bool
	if err := pool.QueryRow(ctx, `SELECT revoked_by_platform FROM partner_api_keys WHERE id=$1`, keyID).Scan(&byPlatform); err != nil || !byPlatform {
		t.Fatalf("platform revocation not recorded: %v", err)
	}
	var decisions int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM admin_owner_command_decisions WHERE owner='partner-web-service'`).Scan(&decisions); err != nil || decisions != 3 {
		t.Fatalf("owner ledger rows = %d %v", decisions, err)
	}
}
