package bookingrepo

import (
	"context"
	"sync"
	"testing"

	"github.com/google/uuid"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
)

func idempotentTestBooking(customerID string) bookingmodels.Booking {
	return bookingmodels.Booking{ID: uuid.NewString(), CustomerID: customerID, PickupAddress: "A", PickupLat: 6.5, PickupLng: 3.3,
		DropoffAddress: "B", DropoffLat: 6.6, DropoffLng: 3.4, CargoWeightKg: 100,
		PaymentMethod: bookingmodels.PaymentMethodWallet, PaymentStatus: bookingmodels.PaymentStatusUnpaid, Status: bookingmodels.StatusPendingMatch}
}

// TestPostgresCreateIdempotent pins the unique (customer_id, key) index: a
// replay returns the original row and fingerprint, concurrent inserts create
// exactly one booking, and keys are scoped per customer.
func TestPostgresCreateIdempotent(t *testing.T) {
	repo, pool := secureHandoverTestRepository(t)
	ctx := context.Background()
	customer, other := uuid.NewString(), uuid.NewString()
	t.Cleanup(func() {
		_, _ = pool.Exec(context.Background(), `DELETE FROM haulage_bookings WHERE customer_id = ANY($1::uuid[])`, []string{customer, other})
	})

	first, fp, replayed, err := repo.CreateIdempotent(ctx, idempotentTestBooking(customer), "k1", "fp-a")
	if err != nil || replayed || fp != "fp-a" {
		t.Fatalf("first: replayed=%v fp=%s err=%v", replayed, fp, err)
	}
	again, fp, replayed, err := repo.CreateIdempotent(ctx, idempotentTestBooking(customer), "k1", "fp-b")
	if err != nil || !replayed || again.ID != first.ID || fp != "fp-a" {
		t.Fatalf("replay: id=%s replayed=%v fp=%s err=%v", again.ID, replayed, fp, err)
	}
	found, fp, ok, err := repo.FindByCreateKey(ctx, customer, "k1")
	if err != nil || !ok || found.ID != first.ID || fp != "fp-a" {
		t.Fatalf("find: %v %v %s %v", found.ID, ok, fp, err)
	}
	if _, _, ok, err := repo.FindByCreateKey(ctx, other, "k1"); err != nil || ok {
		t.Fatalf("cross-customer find: %v %v", ok, err)
	}

	const n = 10
	var wg sync.WaitGroup
	ids := make([]string, n)
	errs := make([]error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			b, _, _, err := repo.CreateIdempotent(ctx, idempotentTestBooking(other), "race", "fp")
			ids[i], errs[i] = b.ID, err
		}(i)
	}
	wg.Wait()
	for i := range ids {
		if errs[i] != nil || ids[i] != ids[0] {
			t.Fatalf("attempt %d: id=%s err=%v", i, ids[i], errs[i])
		}
	}
	var count int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM haulage_bookings WHERE customer_id = $1 AND create_idempotency_key = 'race'`, other).Scan(&count); err != nil {
		t.Fatal(err)
	}
	if count != 1 {
		t.Fatalf("rows = %d, want 1", count)
	}
	// Unkeyed creates are unaffected by the partial unique index.
	for i := 0; i < 2; i++ {
		if _, err := repo.Create(ctx, idempotentTestBooking(other)); err != nil {
			t.Fatalf("plain create: %v", err)
		}
	}
}
