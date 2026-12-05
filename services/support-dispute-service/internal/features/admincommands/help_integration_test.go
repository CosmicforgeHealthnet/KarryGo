package admincommands_test

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/support-dispute-service/internal/database"
	"cosmicforge/logistics/services/support-dispute-service/internal/features/admincommands"
	"cosmicforge/logistics/services/support-dispute-service/internal/features/adminresources"
	supportrepositories "cosmicforge/logistics/services/support-dispute-service/internal/features/support/repositories"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func helpPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("SUPPORT_DISPUTE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("set SUPPORT_DISPUTE_TEST_DATABASE_URL")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	_, file, _, _ := runtime.Caller(0)
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))
	old, _ := os.Getwd()
	if err := os.Chdir(root); err != nil {
		t.Fatal(err)
	}
	defer os.Chdir(old)
	// The runner re-applies every file on every start: twice must be a no-op.
	for i := 0; i < 2; i++ {
		if err := database.ApplyMigrations(ctx, pool); err != nil {
			t.Fatalf("apply migrations (pass %d): %v", i+1, err)
		}
	}
	return pool
}

// HQ authors, publishes and retires FAQ content through Support's owner
// executor. The public FAQ route serves only published articles of active
// categories; every change is version fenced and kept in immutable history.
func TestHelpCentreArticlesAndCategoriesThroughOwnerExecutor(t *testing.T) {
	pool := helpPool(t)
	ctx := context.Background()
	executor := admincommands.Executor{}
	staff := "hq-care-" + uuid.NewString()
	apply := func(action, caseRef string, version int64, params map[string]string) (admincommand.Transition, error) {
		var out admincommand.Transition
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx)
		in := admincommand.Execution{Command: admincommand.Command{ContractVersion: admincommands.Spec().Contract, OperationID: uuid.NewString(), SubjectKind: "help-centres", SubjectID: admincommands.HelpCentreID, CaseRef: caseRef, Action: action, ExpectedVersion: version, IdempotencyKey: uuid.NewString(), ReasonCode: "CONTENT_UPDATE", Params: params, RequestedAt: time.Now().UTC()}, Spec: admincommands.Spec().Actions[action], DecisionID: uuid.NewString(), Staff: staff, Purpose: "customer-care", Scope: adminpolicy.Scope{Product: "karryam"}, Now: time.Now().UTC()}
		out, err = executor.Apply(ctx, tx, in)
		if err == nil {
			err = tx.Commit(ctx)
		}
		return out, err
	}
	code := "hq_" + strings.ReplaceAll(uuid.NewString()[:8], "-", "")
	if out, err := apply("CREATE_HELP_CATEGORY", code, 0, map[string]string{"name": "Wallet help", "sort_order": "3"}); err != nil || out.ResultingState != "ACTIVE" {
		t.Fatalf("create category: %#v %v", out, err)
	}
	if _, err := apply("CREATE_HELP_CATEGORY", code, 0, map[string]string{"name": "Again"}); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("duplicate category: %v", err)
	}
	article := uuid.NewString()
	body := "Line one about refunds.\nLine two with <b>markup</b>."
	if _, err := apply("CREATE_HELP_ARTICLE", article, 0, map[string]string{"title": "How do HQ refunds work?", "body": body, "audience": "CUSTOMER", "category_code": "missing_code"}); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("article in unknown category: %v", err)
	}
	if out, err := apply("CREATE_HELP_ARTICLE", article, 0, map[string]string{"title": "How do HQ refunds work?", "body": body, "audience": "CUSTOMER", "category_code": code}); err != nil || out.ResultingState != "DRAFT" {
		t.Fatalf("create article: %#v %v", out, err)
	}
	repo := supportrepositories.NewPostgresSupportRepository(pool)
	published := func() bool {
		articles, err := repo.ListHelpArticles(ctx, "customer")
		if err != nil {
			t.Fatal(err)
		}
		for _, a := range articles {
			if a.ID == article {
				return true
			}
		}
		return false
	}
	if published() {
		t.Fatal("draft article served publicly")
	}
	if _, err := apply("PUBLISH_HELP_ARTICLE", article, 2, nil); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale version: %v", err)
	}
	if out, err := apply("PUBLISH_HELP_ARTICLE", article, 1, nil); err != nil || out.ResultingState != "PUBLISHED" {
		t.Fatalf("publish: %#v %v", out, err)
	}
	if !published() {
		t.Fatal("published article not served")
	}
	if _, err := apply("PUBLISH_HELP_ARTICLE", article, 2, nil); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("republish: %v", err)
	}
	if _, err := apply("UPDATE_HELP_ARTICLE", article, 2, map[string]string{"title": "How refunds work"}); err != nil {
		t.Fatalf("update: %v", err)
	}
	if _, err := apply("UPDATE_HELP_ARTICLE", article, 3, nil); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("empty update: %v", err)
	}
	// Retiring the category hides its articles; restoring brings them back.
	if _, err := apply("RETIRE_HELP_CATEGORY", code, 1, nil); err != nil {
		t.Fatalf("retire: %v", err)
	}
	if published() {
		t.Fatal("article of a retired category served")
	}
	if _, err := apply("RESTORE_HELP_CATEGORY", code, 2, nil); err != nil {
		t.Fatalf("restore: %v", err)
	}
	if !published() {
		t.Fatal("restored category's article not served")
	}
	if _, err := apply("UNPUBLISH_HELP_ARTICLE", article, 3, nil); err != nil {
		t.Fatalf("unpublish: %v", err)
	}
	if published() {
		t.Fatal("unpublished article served")
	}

	if _, err := pool.Exec(ctx, `UPDATE help_content_history SET action='X' WHERE item_ref=$1`, article); err == nil {
		t.Fatal("help content history is mutable")
	}
	var versions int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM help_content_history WHERE item_ref=$1`, article).Scan(&versions); err != nil || versions != 4 {
		t.Fatalf("article history rows = %d %v", versions, err)
	}

	// Reads: every help projection compiles against the migrated schema,
	// stays inside its definition, labels with the title only and never
	// discloses the body.
	profile := adminowner.SupportProfile()
	tx, err := pool.BeginTx(ctx, pgx.TxOptions{AccessMode: pgx.ReadOnly})
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	for kind, ref := range map[string]string{"help-centres": admincommands.HelpCentreID, "help-articles": article, "help-categories": code} {
		item, err := adminresources.Source().Read(ctx, tx, kind, ref, true)
		if err != nil {
			t.Fatalf("read %s: %v", kind, err)
		}
		if err := adminowner.ValidateResource(item, profile.Definitions[kind], true); err != nil {
			t.Fatalf("%s outside its definition: %v %#v", kind, err, item)
		}
		raw, _ := json.Marshal(item)
		if strings.Contains(string(raw), "Line one") || strings.Contains(string(raw), "markup") {
			t.Fatalf("%s disclosed the article body: %s", kind, raw)
		}
		if _, err := adminresources.Source().Binding(ctx, tx, kind, ref); err != nil {
			t.Fatalf("bind %s: %v", kind, err)
		}
	}
	item, _ := adminresources.Source().Read(ctx, tx, "help-articles", article, true)
	if item.Label == nil || *item.Label != "How refunds work" || item.SourceVersion == nil || *item.SourceVersion != 4 || len(item.Timeline) != 4 {
		t.Fatalf("article projection: %#v", item)
	}
	if version, state, err := executor.Current(ctx, tx, "help-centres", admincommands.HelpCentreID); err != nil || version < 1 || state != "ACTIVE" {
		t.Fatalf("help centre current: %d %q %v", version, state, err)
	}
}
