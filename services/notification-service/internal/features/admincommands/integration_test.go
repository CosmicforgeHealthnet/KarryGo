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

	"cosmicforge/logistics/services/notification-service/internal/database"
	"cosmicforge/logistics/services/notification-service/internal/features/admincommands"
	"cosmicforge/logistics/services/notification-service/internal/features/adminfeed"
	"cosmicforge/logistics/services/notification-service/internal/features/adminresources"
	messagerepositories "cosmicforge/logistics/services/notification-service/internal/features/messages/repositories"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func notificationPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("NOTIFICATION_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("NOTIFICATION_TEST_DATABASE_URL is required")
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
	// The runner applies every file on every start: twice must be a no-op.
	for i := 0; i < 2; i++ {
		if err := database.ApplyMigrations(ctx, pool); err != nil {
			t.Fatalf("apply migrations (pass %d): %v", i+1, err)
		}
	}
	return pool
}

// HQ manages templates and re-sends failed messages through Notification's
// own executor; the message pipeline sees the result, and every read stays
// inside its minimized definition (no copy, contact data or device token).
func TestNotificationTemplatesResendAndMinimizedReads(t *testing.T) {
	pool := notificationPool(t)
	ctx := context.Background()
	executor := admincommands.Executor{}
	staff := "hq-dev-" + uuid.NewString()
	apply := func(kind, id, caseRef, action string, version int64, params map[string]string) (admincommand.Transition, error) {
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx)
		in := admincommand.Execution{Command: admincommand.Command{ContractVersion: admincommands.Spec().Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, CaseRef: caseRef, Action: action, ExpectedVersion: version, IdempotencyKey: uuid.NewString(), ReasonCode: "PLATFORM_OPERATIONS", Params: params, RequestedAt: time.Now().UTC()}, Spec: admincommands.Spec().Actions[action], DecisionID: uuid.NewString(), Staff: staff, Purpose: "platform-operations", Scope: adminpolicy.Scope{Product: "karryam"}, Now: time.Now().UTC()}
		out, err := executor.Apply(ctx, tx, in)
		if err == nil {
			err = tx.Commit(ctx)
		}
		return out, err
	}
	repo := messagerepositories.NewPostgresNotificationRepository(pool)
	key := "hq.test." + strings.ReplaceAll(uuid.NewString()[:8], "-", "")
	ref := key + ":en-NG"
	upsert := func(version int64, title string) (admincommand.Transition, error) {
		return apply("template-catalogues", admincommands.CatalogueID, ref, "UPSERT_TEMPLATE", version, map[string]string{"title": title, "body": "Hello {{name}},\nyour trip is confirmed.", "channels": "push,email"})
	}
	if out, err := upsert(0, "Trip confirmed"); err != nil || out.ResultingState != "ACTIVE" {
		t.Fatalf("create template: %#v %v", out, err)
	}
	if _, err := upsert(0, "Again"); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale create: %v", err)
	}
	if _, err := upsert(1, "Your trip is confirmed"); err != nil {
		t.Fatalf("new content version: %v", err)
	}
	tpl, found, err := repo.GetTemplate(ctx, key, "en-NG")
	if err != nil || !found || tpl.Title != "Your trip is confirmed" {
		t.Fatalf("pipeline template: %#v %v %v", tpl, found, err)
	}
	if _, err := apply("template-catalogues", admincommands.CatalogueID, ref, "DISABLE_TEMPLATE", 2, nil); err != nil {
		t.Fatalf("disable: %v", err)
	}
	if _, found, _ = repo.GetTemplate(ctx, key, "en-NG"); found {
		t.Fatal("disabled template still resolved by the pipeline")
	}
	if _, err := apply("template-catalogues", admincommands.CatalogueID, ref, "DISABLE_TEMPLATE", 3, nil); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("repeat disable: %v", err)
	}
	if _, err := apply("template-catalogues", admincommands.CatalogueID, ref, "ENABLE_TEMPLATE", 3, nil); err != nil {
		t.Fatalf("enable: %v", err)
	}
	if _, err := apply("template-catalogues", admincommands.CatalogueID, "Bad Key:en-NG", "DISABLE_TEMPLATE", 0, nil); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("malformed template reference: %v", err)
	}
	var versions int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM notification_template_versions WHERE key=$1`, key).Scan(&versions); err != nil || versions != 2 {
		t.Fatalf("content versions = %d %v", versions, err)
	}
	if _, err := pool.Exec(ctx, `UPDATE notification_template_versions SET title='x' WHERE key=$1`, key); err == nil {
		t.Fatal("template content history is mutable")
	}

	// A message with one sent and one dead-lettered delivery: resend re-arms
	// only the failed delivery for the retry worker.
	message, sent, dead := uuid.NewString(), uuid.NewString(), uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO notification_messages(id,idempotency_key,source_service,event_type,recipient_type,recipient_id,recipient_email,channels,template_key,title,body,status) VALUES($1,$2,'driver-dispatch-delivery-service','delivery.matched','customer','cust-1','PRIVATE@example.invalid','["push","email"]',$3,'PRIVATE_TITLE','PRIVATE_BODY','dead_lettered')`, message, uuid.NewString(), key); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO notification_deliveries(id,message_id,channel,status,attempts,provider,last_error) VALUES($1,$3,'push','sent',1,'firebase',NULL),($2,$3,'email','dead_lettered',5,'smtp','PRIVATE_ERROR')`, sent, dead, message); err != nil {
		t.Fatal(err)
	}
	if _, err := apply("messages", message, "", "RESEND_MESSAGE", 2, nil); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale resend: %v", err)
	}
	if out, err := apply("messages", message, "", "RESEND_MESSAGE", 1, nil); err != nil || out.ResultingState != "RETRYING" || out.PriorState != "DEAD_LETTERED" {
		t.Fatalf("resend: %#v %v", out, err)
	}
	due, err := repo.ListDueRetryDeliveries(ctx, 100)
	if err != nil {
		t.Fatal(err)
	}
	rearmed := map[string]bool{}
	for _, d := range due {
		rearmed[d.ID] = true
	}
	if !rearmed[dead] || rearmed[sent] {
		t.Fatalf("retry worker queue: dead=%v sent=%v", rearmed[dead], rearmed[sent])
	}
	if _, err := apply("messages", message, "", "RESEND_MESSAGE", 2, nil); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("resend with nothing failed: %v", err)
	}

	device := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO notification_devices(id,recipient_type,recipient_id,token,platform,app) VALUES($1,'customer','cust-1',$2,'android','customer')`, device, "PRIVATE_TOKEN_"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}

	profile := adminowner.NotificationProfile()
	source := adminfeed.Composite()
	tx, err := pool.BeginTx(ctx, pgx.TxOptions{AccessMode: pgx.ReadOnly})
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	for kind, id := range map[string]string{"messages": message, "deliveries": dead, "template-catalogues": admincommands.CatalogueID, "templates": ref, "devices": device} {
		item, err := source.Read(ctx, tx, kind, id, true)
		if err != nil {
			t.Fatalf("read %s: %v", kind, err)
		}
		if err := adminowner.ValidateResource(item, profile.Definitions[kind], true); err != nil {
			t.Fatalf("%s outside its definition: %v %#v", kind, err, item)
		}
		raw, _ := json.Marshal(item)
		if strings.Contains(string(raw), "PRIVATE") || strings.Contains(string(raw), "Hello") {
			t.Fatalf("%s disclosed private content: %s", kind, raw)
		}
		if _, err := source.Binding(ctx, tx, kind, id); err != nil {
			t.Fatalf("bind %s: %v", kind, err)
		}
	}
	for kind := range adminresources.Specs() {
		if _, err := source.Read(ctx, tx, kind, "00000000-0000-4000-8000-000000000000", false); !errors.Is(err, pgx.ErrNoRows) {
			t.Fatalf("absent %s: %v", kind, err)
		}
	}
	item, _ := source.Read(ctx, tx, "templates", ref, true)
	if item.SourceVersion == nil || *item.SourceVersion != 4 || len(item.Timeline) != 2 || *item.Status != "ACTIVE" {
		t.Fatalf("template projection: %#v", item)
	}
	if version, state, err := executor.Current(ctx, tx, "messages", message); err != nil || version != 2 || state != "RETRYING" {
		t.Fatalf("message current: %d %s %v", version, state, err)
	}
}
