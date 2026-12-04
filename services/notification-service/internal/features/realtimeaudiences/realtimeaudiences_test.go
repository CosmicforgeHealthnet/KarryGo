package realtimeaudiences

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/notification-service/internal/database"
	messageclients "cosmicforge/logistics/services/notification-service/internal/features/messages/clients"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

type recordingHub struct {
	mu   sync.Mutex
	sent []messageclients.RealtimeMessage
}

func (h *recordingHub) SendRealtime(_ context.Context, m messageclients.RealtimeMessage) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.sent = append(h.sent, m)
	return nil
}

func (h *recordingHub) count() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.sent)
}

func testPool(t *testing.T) *pgxpool.Pool {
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
	previous, _ := os.Getwd()
	if err = os.Chdir(filepath.Join("..", "..", "..")); err != nil {
		t.Fatal(err)
	}
	err = database.ApplyMigrations(ctx, pool)
	_ = os.Chdir(previous)
	if err != nil {
		t.Fatal(err)
	}
	return pool
}

func TestNormalizeMembersRejectsDotsAndDedupes(t *testing.T) {
	members, hash, err := normalizeMembers([]Member{{"fleet_user", "b"}, {"fleet_user", "a"}, {"fleet_user", "a"}})
	if err != nil || len(members) != 2 || members[0].RecipientID != "a" || hash == "" {
		t.Fatalf("members=%v err=%v", members, err)
	}
	_, other, _ := normalizeMembers([]Member{{"fleet_user", "a"}, {"fleet_user", "b"}})
	if other != hash {
		t.Fatal("hash must not depend on order")
	}
	if _, _, err := normalizeMembers([]Member{{"fleet_user", "a.b"}}); err == nil {
		t.Fatal("dotted recipient accepted")
	}
}

// TestRegisterUpdateRemovePublish covers the X4 audience lifecycle: register,
// idempotent re-register, publish once per idempotency key over the hub,
// member update, ownership isolation between callers, and removal.
func TestRegisterUpdateRemovePublish(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	hub := &recordingHub{}
	service := NewService(pool, hub)
	key := "fleet-org-" + uuid.NewString()[:8] + "-operations"
	caller := "fleet-partner-service"
	run := uuid.NewString()[:8]
	two := RegisterInput{AudienceType: "organization_staff", OrganizationID: "org_1",
		Members: []Member{{"fleet_organization_user", "oru_1"}, {"fleet_organization_user", "oru_2"}}}

	a, changed, err := service.Register(ctx, caller, key, two)
	if err != nil || !changed || a.MemberCount != 2 || a.Version != 1 || a.Status != "ACTIVE" {
		t.Fatalf("register = %+v changed=%v err=%v", a, changed, err)
	}
	if a, changed, err = service.Register(ctx, caller, key, two); err != nil || changed || a.Version != 1 {
		t.Fatalf("re-register = %+v changed=%v err=%v", a, changed, err)
	}
	if _, err := service.Get(ctx, "vendor-service", key); err == nil {
		t.Fatal("another caller read the audience")
	}
	publish := PublishInput{IdempotencyKey: "evt_1" + run, EventType: "assignment.created", Data: map[string]any{"eventId": "evt_1"}}
	result, err := service.Publish(ctx, caller, key, publish)
	if err != nil || result.Duplicate || result.RecipientCount != 2 || hub.count() != 2 {
		t.Fatalf("publish = %+v err=%v sent=%d", result, err, hub.count())
	}
	if hub.sent[0].Data["audience_key"] != key || hub.sent[0].EventType != "assignment.created" {
		t.Fatalf("message = %+v", hub.sent[0])
	}
	if result, err = service.Publish(ctx, caller, key, publish); err != nil || !result.Duplicate || hub.count() != 2 {
		t.Fatalf("duplicate publish = %+v err=%v sent=%d", result, err, hub.count())
	}
	if _, err := service.Publish(ctx, "vendor-service", key, PublishInput{IdempotencyKey: "x", EventType: "e"}); err == nil {
		t.Fatal("another caller published to the audience")
	}
	if a, changed, err = service.Register(ctx, caller, key, RegisterInput{AudienceType: "organization_staff",
		Members: []Member{{"fleet_organization_user", "oru_3"}}}); err != nil || !changed || a.Version != 2 || a.MemberCount != 1 {
		t.Fatalf("update = %+v changed=%v err=%v", a, changed, err)
	}
	if result, err = service.Publish(ctx, caller, key, PublishInput{IdempotencyKey: "evt_2" + run, EventType: "assignment.accepted"}); err != nil || result.RecipientCount != 1 {
		t.Fatalf("publish after update = %+v err=%v", result, err)
	}
	if hub.sent[len(hub.sent)-1].RecipientID != "oru_3" {
		t.Fatalf("last recipient = %s", hub.sent[len(hub.sent)-1].RecipientID)
	}
	if err := service.Remove(ctx, caller, key); err != nil {
		t.Fatal(err)
	}
	if err := service.Remove(ctx, caller, key); err != nil {
		t.Fatal("remove must be idempotent")
	}
	if _, err := service.Publish(ctx, caller, key, PublishInput{IdempotencyKey: "evt_3" + run, EventType: "e"}); err == nil {
		t.Fatal("published to a removed audience")
	}
	if a, changed, err = service.Register(ctx, caller, key, two); err != nil || !changed || a.Status != "ACTIVE" || a.MemberCount != 2 {
		t.Fatalf("reactivate = %+v changed=%v err=%v", a, changed, err)
	}
}

func TestRoutesRequireAnAllowlistedSignedCaller(t *testing.T) {
	pool := testPool(t)
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(httpx.ErrorHandler())
	secrets := serviceauth.Secrets{"fleet-partner-service": []byte("fleet"), "vendor-service": []byte("vendor")}
	Register(router.Group("/api/v1/notifications"), NewService(pool, &recordingHub{}), secrets, []string{"fleet-partner-service"})
	key := "fleet-org-" + uuid.NewString()[:8] + "-operations"
	call := func(caller, method, path string, body any) int {
		raw, _ := json.Marshal(body)
		req := httptest.NewRequest(method, path, bytes.NewReader(raw))
		req.Header.Set("Content-Type", "application/json")
		_ = serviceauth.SignRequest(req, caller, secrets[caller], raw, time.Now().UTC())
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w.Code
	}
	path := "/api/v1/notifications/realtime/audiences/" + key
	register := map[string]any{"audience_type": "organization_staff", "members": []map[string]string{{"recipient_type": "fleet_organization_user", "recipient_id": "oru_1"}}}
	if code := call("vendor-service", http.MethodPut, path, register); code != http.StatusForbidden {
		t.Fatalf("non-allowlisted caller = %d", code)
	}
	if code := call("fleet-partner-service", http.MethodPut, path, register); code != http.StatusOK {
		t.Fatalf("register = %d", code)
	}
	if code := call("fleet-partner-service", http.MethodPost, path+"/publish", map[string]any{"idempotency_key": "evt_9_" + uuid.NewString(), "event_type": "assignment.created"}); code != http.StatusAccepted {
		t.Fatalf("publish = %d", code)
	}
	if code := call("fleet-partner-service", http.MethodPut, "/api/v1/notifications/realtime/audiences/BAD.KEY", register); code != http.StatusUnprocessableEntity && code != http.StatusBadRequest {
		t.Fatalf("bad key = %d", code)
	}
	if code := call("fleet-partner-service", http.MethodDelete, path, nil); code != http.StatusOK {
		t.Fatalf("remove = %d", code)
	}
}
