package bookingreviews

import (
	"context"
	"errors"
	"os"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func reviewsTestDB(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("TAXI_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TAXI_TEST_DATABASE_URL is required for booking_reviews repository integration tests")
	}
	pool, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func mustExec(t *testing.T, db *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := db.Exec(context.Background(), sql, args...); err != nil {
		t.Fatalf("seed: %v", err)
	}
}

// seedReviewsFixture inserts a market/zone/provider/completed-booking
// quadruple so booking_reviews' foreign keys are satisfiable.
func seedReviewsFixture(t *testing.T, db *pgxpool.Pool) (bookingID, customerID, providerID string) {
	t.Helper()
	marketID := uuid.NewString()
	zoneID := uuid.NewString()
	providerID = uuid.NewString()
	customerID = uuid.NewString()
	bookingID = uuid.NewString()
	code := "REV-" + uuid.NewString()[:8]

	mustExec(t, db, `INSERT INTO markets (id, country, name, code) VALUES ($1, 'NG', 'Test Market', $2)`, marketID, code)
	mustExec(t, db, `
		INSERT INTO operating_zones (id, market_id, name, code, center_lat, center_lng, match_radius_km, supported_classes)
		VALUES ($1, $2, 'Test Zone', $3, 1.0, -10.0, 10, '{economy}')
	`, zoneID, marketID, code)
	mustExec(t, db, `INSERT INTO taxi_providers (id, phone) VALUES ($1, $2)`, providerID, "+234"+providerID[:10])
	mustExec(t, db, `
		INSERT INTO taxi_bookings (id, customer_id, provider_id, market_id, operating_zone_id, vehicle_class, status, pricing_quote_reference)
		VALUES ($1, $2, $3, $4, $5, 'economy', 'completed', 'quote-ref-test')
	`, bookingID, customerID, providerID, marketID, zoneID)

	t.Cleanup(func() {
		cctx := context.Background()
		_, _ = db.Exec(cctx, `DELETE FROM booking_reviews WHERE booking_id = $1`, bookingID)
		_, _ = db.Exec(cctx, `DELETE FROM taxi_bookings WHERE id = $1`, bookingID)
		_, _ = db.Exec(cctx, `DELETE FROM taxi_providers WHERE id = $1`, providerID)
		_, _ = db.Exec(cctx, `DELETE FROM markets WHERE id = $1`, marketID)
	})
	return bookingID, customerID, providerID
}

func TestPostgresRepository_CreateThenGetForBookingRoundTrips(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	recommends := true
	created, err := repo.Create(context.Background(), Review{
		BookingID: bookingID, Direction: DirectionCustomerToProvider,
		CustomerID: customerID, ProviderID: providerID,
		Rating: 5, ReviewText: "Great ride", Tags: []string{"clean_car", "safe_driving"},
		RecommendsDriver: &recommends,
	})
	if err != nil {
		t.Fatalf("Create: %v", err)
	}
	if created.ID == "" {
		t.Error("created.ID is empty, want a generated UUID")
	}

	all, err := repo.GetForBooking(context.Background(), bookingID)
	if err != nil {
		t.Fatalf("GetForBooking: %v", err)
	}
	if len(all) != 1 {
		t.Fatalf("len(all) = %d, want 1", len(all))
	}
	if all[0].Rating != 5 || len(all[0].Tags) != 2 || all[0].RecommendsDriver == nil || !*all[0].RecommendsDriver {
		t.Errorf("stored review = %+v, want it to round-trip exactly", all[0])
	}
}

func TestPostgresRepository_CreateWithNilTagsSucceeds(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	// tags is NOT NULL DEFAULT '{}' -- a Go nil []string must not violate
	// that constraint (the exact bug already found and fixed once in
	// bookingtelemetry.Insert; this proves the same fix applied here works).
	_, err := repo.Create(context.Background(), Review{
		BookingID: bookingID, Direction: DirectionCustomerToProvider,
		CustomerID: customerID, ProviderID: providerID, Rating: 4,
	})
	if err != nil {
		t.Fatalf("Create with nil Tags: %v", err)
	}
}

func TestPostgresRepository_DuplicateDirectionIsRejectedByRealUniqueConstraint(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	rev := Review{BookingID: bookingID, Direction: DirectionCustomerToProvider, CustomerID: customerID, ProviderID: providerID, Rating: 5}
	if _, err := repo.Create(context.Background(), rev); err != nil {
		t.Fatalf("first Create: %v", err)
	}

	_, err := repo.Create(context.Background(), rev)
	if err == nil {
		t.Fatal("expected the second Create over the same (booking_id, direction) to fail")
	}
	var pgErr *pgconn.PgError
	if !errors.As(err, &pgErr) || pgErr.Code != "23505" {
		t.Errorf("err = %v, want a real Postgres unique-violation (23505) -- this is what bookingusecases.submitReview maps to a friendly Conflict", err)
	}
}

func TestPostgresRepository_BothDirectionsCoexist(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	if _, err := repo.Create(context.Background(), Review{
		BookingID: bookingID, Direction: DirectionCustomerToProvider, CustomerID: customerID, ProviderID: providerID, Rating: 5,
	}); err != nil {
		t.Fatalf("customer->provider Create: %v", err)
	}
	if _, err := repo.Create(context.Background(), Review{
		BookingID: bookingID, Direction: DirectionProviderToCustomer, CustomerID: customerID, ProviderID: providerID, Rating: 3,
	}); err != nil {
		t.Fatalf("provider->customer Create: %v", err)
	}

	all, err := repo.GetForBooking(context.Background(), bookingID)
	if err != nil {
		t.Fatalf("GetForBooking: %v", err)
	}
	if len(all) != 2 {
		t.Fatalf("len(all) = %d, want 2 (both directions)", len(all))
	}
}

func TestPostgresRepository_GetForBookingEmptyWhenNoneSubmitted(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, _, _ := seedReviewsFixture(t, db)

	all, err := repo.GetForBooking(context.Background(), bookingID)
	if err != nil {
		t.Fatalf("GetForBooking: %v", err)
	}
	if len(all) != 0 {
		t.Errorf("len(all) = %d, want 0", len(all))
	}
}

// providerRating reads the driver's stored public rating.
func providerRating(t *testing.T, db *pgxpool.Pool, providerID string) (float64, bool) {
	t.Helper()
	var rating *float64
	if err := db.QueryRow(context.Background(),
		`SELECT rating FROM taxi_providers WHERE id = $1`, providerID).Scan(&rating); err != nil {
		t.Fatalf("read rating: %v", err)
	}
	if rating == nil {
		return 0, false
	}
	return *rating, true
}

// Regression: booking_reviews rows accumulated but taxi_providers.rating was
// never written by anything in the service, so every driver read back as the
// column default (5.00) no matter how they had actually been rated.
func TestCreate_CustomerReviewRecomputesProviderRating(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	// A second completed booking for the same driver, so the stored rating
	// has to be a genuine average rather than a copy of one score.
	secondBooking := uuid.NewString()
	var marketID, zoneID string
	if err := db.QueryRow(context.Background(),
		`SELECT market_id::text, operating_zone_id::text FROM taxi_bookings WHERE id = $1`,
		bookingID).Scan(&marketID, &zoneID); err != nil {
		t.Fatalf("read fixture ids: %v", err)
	}
	mustExec(t, db, `
		INSERT INTO taxi_bookings (id, customer_id, provider_id, market_id, operating_zone_id, vehicle_class, status, pricing_quote_reference)
		VALUES ($1, $2, $3, $4, $5, 'economy', 'completed', 'quote-ref-test-2')
	`, secondBooking, customerID, providerID, marketID, zoneID)
	t.Cleanup(func() {
		cctx := context.Background()
		_, _ = db.Exec(cctx, `DELETE FROM booking_reviews WHERE booking_id = $1`, secondBooking)
		_, _ = db.Exec(cctx, `DELETE FROM taxi_bookings WHERE id = $1`, secondBooking)
	})

	ctx := context.Background()
	if _, err := repo.Create(ctx, Review{
		BookingID: bookingID, Direction: DirectionCustomerToProvider,
		CustomerID: customerID, ProviderID: providerID, Rating: 5,
	}); err != nil {
		t.Fatalf("create first review: %v", err)
	}
	if got, ok := providerRating(t, db, providerID); !ok || got != 5.00 {
		t.Fatalf("after one 5-star review: rating = %v (set=%v), want 5.00", got, ok)
	}

	if _, err := repo.Create(ctx, Review{
		BookingID: secondBooking, Direction: DirectionCustomerToProvider,
		CustomerID: customerID, ProviderID: providerID, Rating: 2,
	}); err != nil {
		t.Fatalf("create second review: %v", err)
	}
	// (5 + 2) / 2 = 3.50 -- a real average, not the 5.00 default.
	if got, _ := providerRating(t, db, providerID); got != 3.50 {
		t.Fatalf("after 5-star and 2-star reviews: rating = %v, want 3.50", got)
	}
}

// The driver rating the passenger must never move the driver's own score.
func TestCreate_ProviderReviewLeavesProviderRatingAlone(t *testing.T) {
	db := reviewsTestDB(t)
	repo := NewPostgresRepository(db)
	bookingID, customerID, providerID := seedReviewsFixture(t, db)

	before, _ := providerRating(t, db, providerID)

	if _, err := repo.Create(context.Background(), Review{
		BookingID: bookingID, Direction: DirectionProviderToCustomer,
		CustomerID: customerID, ProviderID: providerID, Rating: 1,
	}); err != nil {
		t.Fatalf("create provider_to_customer review: %v", err)
	}

	if after, _ := providerRating(t, db, providerID); after != before {
		t.Fatalf("driver rating moved from %v to %v after rating a passenger", before, after)
	}
}
