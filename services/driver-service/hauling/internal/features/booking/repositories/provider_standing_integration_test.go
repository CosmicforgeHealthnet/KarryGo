package bookingrepo

import (
	"context"
	"testing"

	"github.com/google/uuid"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
)

// A driver's profile shows total_trips and rating straight from their provider
// row. Nothing used to write either after sign-up, so a driver with nine
// completed trips was shown six and a five-star review never moved the rating.
func TestCompletionAndReviewKeepProviderStandingCurrent(t *testing.T) {
	repo, pool := secureHandoverTestRepository(t)
	ctx := context.Background()
	firstID, customerID, providerID := seedSecureHandoverBooking(t, pool)

	standing := func() (trips int, rating float64) {
		t.Helper()
		if err := pool.QueryRow(ctx, `SELECT total_trips, rating::float8 FROM truck_providers WHERE id=$1`, providerID).Scan(&trips, &rating); err != nil {
			t.Fatal(err)
		}
		return trips, rating
	}
	complete := func(bookingID string) {
		t.Helper()
		if _, err := pool.Exec(ctx, `UPDATE haulage_bookings SET status='delivered' WHERE id=$1`, bookingID); err != nil {
			t.Fatal(err)
		}
		done, err := repo.MarkCompleted(ctx, bookingID)
		if err != nil {
			t.Fatal(err)
		}
		if done.Status != bookingmodels.StatusCompleted || done.CompletedAt == nil {
			t.Fatalf("booking not completed: %+v", done)
		}
	}

	// A total that has already drifted is corrected, not merely incremented.
	if _, err := pool.Exec(ctx, `UPDATE truck_providers SET total_trips=40 WHERE id=$1`, providerID); err != nil {
		t.Fatal(err)
	}
	complete(firstID)
	if trips, _ := standing(); trips != 1 {
		t.Fatalf("after the first completion total_trips = %d, want 1", trips)
	}

	secondID := uuid.NewString()
	if _, err := pool.Exec(ctx, `
		INSERT INTO haulage_bookings(id,customer_id,provider_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,cargo_type,cargo_weight_kg,status)
		VALUES($1,$2,$3,'pickup',1,1,'dropoff',2,2,'general',10,'delivered')`, secondID, customerID, providerID); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_, _ = pool.Exec(context.Background(), `DELETE FROM booking_reviews WHERE provider_id=$1`, providerID)
		_, _ = pool.Exec(context.Background(), `DELETE FROM haulage_bookings WHERE id=$1`, secondID)
	})
	complete(secondID)
	if trips, _ := standing(); trips != 2 {
		t.Fatalf("after the second completion total_trips = %d, want 2", trips)
	}

	// Completing an already-completed booking is refused and counts nothing.
	if _, err := repo.MarkCompleted(ctx, secondID); err == nil {
		t.Fatal("a completed booking was completed again")
	}
	if trips, _ := standing(); trips != 2 {
		t.Fatalf("a refused completion changed total_trips to %d", trips)
	}

	review := func(bookingID string, stars int) {
		t.Helper()
		out, err := repo.CreateReview(ctx, bookingmodels.BookingReview{
			BookingID: bookingID, CustomerID: customerID, ProviderID: providerID, Rating: stars,
		})
		if err != nil {
			t.Fatal(err)
		}
		if out.ID == "" || out.Rating != stars || out.ProviderID != providerID {
			t.Fatalf("review not returned intact: %+v", out)
		}
	}
	review(firstID, 4)
	if _, rating := standing(); rating != 4.00 {
		t.Fatalf("after one 4-star review rating = %.2f, want 4.00", rating)
	}
	review(secondID, 5)
	if _, rating := standing(); rating != 4.50 {
		t.Fatalf("after 4 and 5 stars rating = %.2f, want 4.50", rating)
	}
}
