package bookingusecases

import (
	"context"
	"net/http"
	"sync"
	"testing"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
)

// idemRepo adds the keyed-create capability to the in-memory tracking repo.
type idemRepo struct {
	*trackingRepo
	keyMu sync.Mutex
	keys  map[string]struct{ id, fingerprint string }
}

func newIdemRepo() *idemRepo {
	return &idemRepo{trackingRepo: newTrackingRepo(), keys: map[string]struct{ id, fingerprint string }{}}
}

func (r *idemRepo) FindByCreateKey(_ context.Context, customerID, key string) (bookingmodels.Booking, string, bool, error) {
	r.keyMu.Lock()
	entry, ok := r.keys[customerID+"|"+key]
	r.keyMu.Unlock()
	if !ok {
		return bookingmodels.Booking{}, "", false, nil
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.bookings[entry.id], entry.fingerprint, true, nil
}

func (r *idemRepo) CreateIdempotent(ctx context.Context, b bookingmodels.Booking, key, fingerprint string) (bookingmodels.Booking, string, bool, error) {
	r.keyMu.Lock()
	k := b.CustomerID + "|" + key
	if entry, ok := r.keys[k]; ok {
		r.keyMu.Unlock()
		r.mu.Lock()
		defer r.mu.Unlock()
		return r.bookings[entry.id], entry.fingerprint, true, nil
	}
	defer r.keyMu.Unlock()
	r.keys[k] = struct{ id, fingerprint string }{b.ID, fingerprint}
	created, err := r.trackingRepo.Create(ctx, b)
	return created, fingerprint, false, err
}

func (r *idemRepo) rows() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.bookings)
}

func newIdemFixture(t *testing.T) (*BookingService, *idemRepo) {
	t.Helper()
	f := newStandingFixture(t)
	repo := newIdemRepo()
	f.svc.bookings = repo
	return f.svc, repo
}

func TestCreateBookingWithKey_SameBodyReplaysWithoutSecondBooking(t *testing.T) {
	svc, repo := newIdemFixture(t)
	first, err := svc.CreateBookingWithKey(context.Background(), "key-1", standingInput("c1"))
	if err != nil || first.Replayed {
		t.Fatalf("first: %+v %v", first, err)
	}
	second, err := svc.CreateBookingWithKey(context.Background(), " key-1 ", standingInput("c1"))
	if err != nil || !second.Replayed || second.Booking.ID != first.Booking.ID {
		t.Fatalf("replay: %+v %v", second, err)
	}
	if repo.rows() != 1 {
		t.Fatalf("rows = %d, want 1", repo.rows())
	}
}

func TestCreateBookingWithKey_DifferentBodyConflicts(t *testing.T) {
	svc, repo := newIdemFixture(t)
	if _, err := svc.CreateBookingWithKey(context.Background(), "key-1", standingInput("c1")); err != nil {
		t.Fatal(err)
	}
	changed := standingInput("c1")
	changed.CargoWeightKg = 200
	_, err := svc.CreateBookingWithKey(context.Background(), "key-1", changed)
	assertHaulingCode(t, err, CodeIdempotencyConflict, http.StatusConflict)
	if repo.rows() != 1 {
		t.Fatalf("rows = %d, want 1", repo.rows())
	}
}

func TestCreateBookingWithKey_KeyIsCustomerScoped(t *testing.T) {
	svc, repo := newIdemFixture(t)
	a, err := svc.CreateBookingWithKey(context.Background(), "shared", standingInput("c1"))
	if err != nil {
		t.Fatal(err)
	}
	b, err := svc.CreateBookingWithKey(context.Background(), "shared", standingInput("c2"))
	if err != nil || b.Replayed || b.Booking.ID == a.Booking.ID {
		t.Fatalf("other customer: %+v %v", b, err)
	}
	if repo.rows() != 2 {
		t.Fatalf("rows = %d", repo.rows())
	}
}

func TestCreateBookingWithKey_NoKeyKeepsPlainCreate(t *testing.T) {
	svc, repo := newIdemFixture(t)
	for i := 0; i < 2; i++ {
		res, err := svc.CreateBookingWithKey(context.Background(), "", standingInput("c1"))
		if err != nil || res.Replayed {
			t.Fatalf("%+v %v", res, err)
		}
	}
	if repo.rows() != 2 {
		t.Fatalf("rows = %d, want 2", repo.rows())
	}
}

func TestCreateBookingWithKey_ConcurrentDuplicatesCreateOne(t *testing.T) {
	svc, repo := newIdemFixture(t)
	const n = 12
	var wg sync.WaitGroup
	ids := make([]string, n)
	errs := make([]error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			res, err := svc.CreateBookingWithKey(context.Background(), "race", standingInput("c1"))
			ids[i], errs[i] = res.Booking.ID, err
		}(i)
	}
	wg.Wait()
	for i := range ids {
		if errs[i] != nil || ids[i] != ids[0] {
			t.Fatalf("attempt %d: id=%s err=%v (want %s)", i, ids[i], errs[i], ids[0])
		}
	}
	if repo.rows() != 1 {
		t.Fatalf("rows = %d, want 1", repo.rows())
	}
}

func TestCreateBookingWithKey_RepoWithoutCapabilityFailsClosed(t *testing.T) {
	f := newStandingFixture(t)
	_, err := f.svc.CreateBookingWithKey(context.Background(), "k", standingInput("c1"))
	assertHaulingCode(t, err, "service_unavailable", http.StatusServiceUnavailable)
	f.assertNoSideEffects(t)
}
