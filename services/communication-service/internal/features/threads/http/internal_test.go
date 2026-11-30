package threadhttp

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	threadusecases "cosmicforge/logistics/services/communication-service/internal/features/threads/usecases"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// nonceDB records nonces like the real table: a second insert of the same one
// affects no rows.
type nonceDB struct {
	mu   sync.Mutex
	seen map[string]bool
}

func (n *nonceDB) Exec(_ context.Context, _ string, args ...any) (pgconn.CommandTag, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	key := args[0].(string) + "|" + args[1].(string)
	if n.seen[key] {
		return pgconn.NewCommandTag("INSERT 0 0"), nil
	}
	n.seen[key] = true
	return pgconn.NewCommandTag("INSERT 0 1"), nil
}
func (n *nonceDB) Query(context.Context, string, ...any) (pgx.Rows, error) { return nil, nil }
func (n *nonceDB) QueryRow(context.Context, string, ...any) pgx.Row         { return nil }

var secrets = serviceauth.Secrets{
	"vendor-service":   []byte("vendor-secret-0123456789abcdef"),
	"customer-service": []byte("customer-secret-0123456789abcd"),
	"pricing-service":  []byte("pricing-secret-0123456789abcde"),
}

func router() *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	// As serviceapp mounts it in production: handlers report errors through it.
	r.Use(httpx.ErrorHandler())
	Register(r, Options{
		// Requests that pass the guards fail later inside the service (it has
		// no store); these tests only care whether the guards let them in.
		Service:     threadusecases.NewService(threadusecases.Options{ActorOwners: threadusecases.DefaultActorOwners()}),
		Verifier:    serviceauth.NewVerifier(secrets, 5*time.Minute),
		NonceStore:  &nonceDB{seen: map[string]bool{}},
		ActorOwners: threadusecases.DefaultActorOwners(),
	})
	return r
}

func signed(t *testing.T, caller, method, path string, body []byte) *http.Request {
	t.Helper()
	req := httptest.NewRequest(method, path, bytes.NewReader(body))
	if err := serviceauth.SignRequest(req, caller, secrets[caller], body, time.Now()); err != nil {
		t.Fatal(err)
	}
	return req
}

func do(r *gin.Engine, req *http.Request) int {
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w.Code
}

func TestUnsignedRequestsAreRefused(t *testing.T) {
	r := router()
	for _, path := range []string{"/internal/communication/v1/events", "/internal/communication/v1/sessions"} {
		if code := do(r, httptest.NewRequest(http.MethodPost, path, bytes.NewReader([]byte(`{}`)))); code != http.StatusUnauthorized {
			t.Errorf("%s unsigned: %d", path, code)
		}
	}
	if code := do(r, httptest.NewRequest(http.MethodGet, "/internal/communication/v1/threads", nil)); code != http.StatusUnauthorized {
		t.Errorf("threads unsigned: %d", code)
	}
}

func TestATamperedBodyIsRefused(t *testing.T) {
	r := router()
	req := signed(t, "vendor-service", http.MethodPost, "/internal/communication/v1/sessions", []byte(`{"actorType":"vendor_branch"}`))
	req.Body = http.NoBody
	req.ContentLength = 0
	tampered := httptest.NewRequest(http.MethodPost, "/internal/communication/v1/sessions", bytes.NewReader([]byte(`{"actorType":"customer"}`)))
	tampered.Header = req.Header
	if code := do(r, tampered); code != http.StatusUnauthorized {
		t.Fatalf("tampered body: %d", code)
	}
}

func TestEachRouteNamesItsCallers(t *testing.T) {
	r := router()
	// pricing-service holds a valid secret but drives no chats and signs in
	// no one.
	if code := do(r, signed(t, "pricing-service", http.MethodPost, "/internal/communication/v1/events", []byte(`{}`))); code != http.StatusForbidden {
		t.Errorf("pricing-service events: %d", code)
	}
	if code := do(r, signed(t, "pricing-service", http.MethodPost, "/internal/communication/v1/sessions", []byte(`{}`))); code != http.StatusForbidden {
		t.Errorf("pricing-service sessions: %d", code)
	}
	// customer-service signs in customers but produces no thread events.
	if code := do(r, signed(t, "customer-service", http.MethodPost, "/internal/communication/v1/events", []byte(`{}`))); code != http.StatusForbidden {
		t.Errorf("customer-service events: %d", code)
	}
	// vendor-service asking for a customer's session passes the route guard and
	// is refused by the use case.
	if code := do(r, signed(t, "vendor-service", http.MethodPost, "/internal/communication/v1/sessions",
		[]byte(`{"actorType":"customer","actorId":"cus_1","displayName":"Ada"}`))); code != http.StatusForbidden {
		t.Errorf("vendor-service session for a customer: %d", code)
	}
}

func TestARequestCannotBeReplayed(t *testing.T) {
	r := router()
	body := []byte(`{"actorType":"customer","actorId":"cus_1","displayName":"Ada"}`)
	req := signed(t, "vendor-service", http.MethodPost, "/internal/communication/v1/sessions", body)
	first := do(r, req)
	replay := httptest.NewRequest(http.MethodPost, "/internal/communication/v1/sessions", bytes.NewReader(body))
	replay.Header = req.Header.Clone()
	if first == http.StatusUnauthorized {
		t.Fatal("the first request was refused")
	}
	if code := do(r, replay); code != http.StatusUnauthorized {
		t.Fatalf("replay: %d", code)
	}
}
