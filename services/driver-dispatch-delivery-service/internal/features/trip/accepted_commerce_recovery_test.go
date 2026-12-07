package trip

import (
	"context"
	"cosmicforge/logistics/shared/go/serviceauth"
	"encoding/json"
	"errors"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

type recoverySourceStub struct {
	account string
	err     error
}

func (s recoverySourceStub) CommerceReceiverAccount(context.Context, string) (string, error) {
	return s.account, s.err
}
func (s recoverySourceStub) AcceptedCommerceWithoutTrip(context.Context) ([]RequestAcceptedEvent, error) {
	return nil, nil
}

type contactResolverFunc func(context.Context, string) (string, string, error)

func (f contactResolverFunc) ResolveReceiverContact(ctx context.Context, id string) (string, string, error) {
	return f(ctx, id)
}

func TestAcceptedCommerceReceiverUsesBoundRecipient(t *testing.T) {
	event := RequestAcceptedEvent{BookingID: "booking", CustomerID: "untrusted-event-customer"}
	got, err := resolveAcceptedCommerceReceiver(context.Background(), event, recoverySourceStub{account: "bound-recipient"}, contactResolverFunc(func(_ context.Context, id string) (string, string, error) {
		if id != "bound-recipient" {
			t.Fatalf("looked up event identity: %s", id)
		}
		return "Demo Recipient", "+2348000000001", nil
	}))
	if err != nil || got.ReceiverName != "Demo Recipient" || got.ReceiverPhone != "+2348000000001" {
		t.Fatalf("receiver not hydrated: %v", err)
	}
}
func TestAcceptedCommerceReceiverPreservesExplicitContact(t *testing.T) {
	event := RequestAcceptedEvent{ReceiverName: "Guest", ReceiverPhone: "+2348000000002"}
	got, err := resolveAcceptedCommerceReceiver(context.Background(), event, recoverySourceStub{err: errors.New("must not read")}, contactResolverFunc(func(context.Context, string) (string, string, error) {
		t.Fatal("must not resolve guest")
		return "", "", nil
	}))
	if err != nil || got != event {
		t.Fatal("explicit receiver changed")
	}
}
func TestAcceptedCommerceReceiverFailsClosedOnIdentityOutage(t *testing.T) {
	_, err := resolveAcceptedCommerceReceiver(context.Background(), RequestAcceptedEvent{}, recoverySourceStub{account: "bound"}, contactResolverFunc(func(context.Context, string) (string, string, error) { return "", "", errors.New("offline") }))
	if err == nil {
		t.Fatal("identity outage silently accepted")
	}
}
func TestCustomerReceiverContactAuthenticatesAndChecksIdentity(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	wrong := false
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		verifier := serviceauth.NewVerifier(serviceauth.Secrets{"dispatch-delivery-service": secret}, time.Minute)
		if _, err := verifier.VerifyRequest(r); err != nil {
			t.Errorf("unsigned owner lookup: %v", err)
			w.WriteHeader(401)
			return
		}
		if r.URL.Path != "/api/v1/customer/internal/customers/account" {
			t.Errorf("wrong endpoint %s", r.URL.Path)
		}
		if wrong {
			_, _ = w.Write([]byte(`{"success":true,"data":{"id":"foreign","name":"Wrong","phone":"+2348000000001"}}`))
			return
		}
		_, _ = w.Write([]byte(`{"success":true,"data":{"id":"account","name":"Demo Recipient","phone":"+2348000000001"}}`))
	}))
	defer server.Close()
	resolver := NewCustomerReceiverContact(server.URL, secret, time.Second)
	name, phone, err := resolver.ResolveReceiverContact(context.Background(), "account")
	if err != nil || name != "Demo Recipient" || phone == "" {
		t.Fatalf("owner identity not resolved: %v", err)
	}
	wrong = true
	if _, _, err = resolver.ResolveReceiverContact(context.Background(), "account"); err == nil {
		t.Fatal("accepted foreign identity")
	}
}

func TestAcceptedCommerceRecoveryPostgres(t *testing.T) {
	dsn := os.Getenv("DISPATCH_TRIP_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("requires disposable database")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	admin, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close()
	schema := "receiver_recovery_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err = admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	defer admin.Exec(context.Background(), "DROP SCHEMA "+schema+" CASCADE")
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema + ",public"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	paths, err := filepath.Glob("../../../migrations/*.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(paths)
	for _, path := range paths {
		raw, e := os.ReadFile(path)
		if e != nil {
			t.Fatal(e)
		}
		if _, e = pool.Exec(ctx, string(raw)); e != nil {
			t.Fatalf("migration %s: %v", path, e)
		}
	}
	provider, customer, booking := uuid.NewString(), uuid.NewString(), uuid.NewString()
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, e := pool.Exec(ctx, sql, args...); e != nil {
			t.Fatal(e)
		}
	}
	exec(`INSERT INTO providers(id,phone) VALUES($1,'+2348000000001')`, provider)
	exec(`INSERT INTO dispatch_bookings(id,customer_id,status,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone,receiver_customer_id) VALUES($1,$2,'accepted','Test kitchen',6.5095,3.3711,'Test reception',6.5115,3.3725,114600,'','',$2)`, booking, customer)
	raw, _ := json.Marshal(RequestAcceptedEvent{BookingID: booking, CustomerID: customer, FareAmount: 114600, Currency: "NGN", PickupAddress: "Test kitchen", PickupLat: 6.5095, PickupLng: 3.3711, DropoffAddress: "Test reception", DropoffLat: 6.5115, DropoffLng: 3.3725, ServiceTier: "standard"})
	exec(`INSERT INTO request_broadcasts(booking_id,broadcast_radius_km,expires_at,booking_payload,status,accepted_by_provider_id) VALUES($1,5,now()+interval '5 minutes',$2,'accepted',$3)`, booking, raw, provider)
	exec(`INSERT INTO commerce_missions(mission_ref,parent_order_ref,vendor_order_refs,customer_id,booking_id,agreed_fee_minor,status,operation_ref,canonical_ref,plan_version,runtime_state) VALUES('recovery-test','order','{vendor}',$1,$2,114600,'accepted','recovery-test','dcm_recovery_test',1,'ASSIGNED')`, customer, booking)
	repo := NewPostgresRepository(pool)
	events, err := repo.AcceptedCommerceWithoutTrip(ctx)
	if err != nil || len(events) != 1 {
		t.Fatalf("accepted event not recoverable: %d %v", len(events), err)
	}
	svc := NewService(repo, nil).WithHandoverSecret([]byte("0123456789abcdef0123456789abcdef")).WithReceiverContactResolver(contactResolverFunc(func(_ context.Context, id string) (string, string, error) {
		if id != customer {
			t.Fatal("wrong recipient")
		}
		return "Demo Recipient", "+2348000000002", nil
	}))
	first, err := svc.HandleRequestAccepted(ctx, events[0])
	if err != nil {
		t.Fatal(err)
	}
	if first.ReceiverName != "Demo Recipient" || first.ReceiverPhone != "+2348000000002" {
		t.Fatal("trip lost resolved receiver")
	}
	again, err := svc.HandleRequestAccepted(ctx, events[0])
	if err != nil || again.ID != first.ID {
		t.Fatalf("replay duplicated trip: %v", err)
	}
	events, err = repo.AcceptedCommerceWithoutTrip(ctx)
	if err != nil || len(events) != 0 {
		t.Fatalf("completed recovery queued again: %v", err)
	}
}
