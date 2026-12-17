package bookingmodels

import "testing"

func ptr(v float64) *float64 { return &v }

// taxi_providers.rating defaults to 5.00 and the read paths COALESCE NULL to
// the same figure, so the column cannot distinguish "unrated" from "rated
// perfectly". Passengers were shown a 5.0-star driver who had never been
// rated; the projection must withhold the number until it is earned.
func TestPublicDriver_UnratedDriverReportsNoRating(t *testing.T) {
	d := AssignedDriver{
		FirstName: "Moses", LastName: "Adeyemi",
		Rating: ptr(5.00), RatingsCount: 0,
	}
	got := d.Public(true)
	if got.Driver.Rating != nil {
		t.Fatalf("unrated driver exposed rating %v, want null", *got.Driver.Rating)
	}
	if got.Driver.RatingsCount != 0 {
		t.Fatalf("ratings_count = %d, want 0", got.Driver.RatingsCount)
	}
}

func TestPublicDriver_EarnedRatingIsReported(t *testing.T) {
	d := AssignedDriver{
		FirstName: "Moses", LastName: "Adeyemi",
		Rating: ptr(4.50), RatingsCount: 2,
	}
	got := d.Public(true)
	if got.Driver.Rating == nil || *got.Driver.Rating != 4.50 {
		t.Fatalf("rating = %v, want 4.50", got.Driver.Rating)
	}
	if got.Driver.RatingsCount != 2 {
		t.Fatalf("ratings_count = %d, want 2", got.Driver.RatingsCount)
	}
}

// The phone rule is unrelated to ratings but shares this projection, so a
// change to one must not quietly loosen the other.
func TestPublicDriver_PhoneWithheldWhenNotContactable(t *testing.T) {
	d := AssignedDriver{FirstName: "Moses", Phone: "+2348112223344"}
	if got := d.Public(false); got.Driver.Phone != "" {
		t.Fatalf("phone exposed when not contactable: %q", got.Driver.Phone)
	}
	if got := d.Public(true); got.Driver.Phone != "+2348112223344" {
		t.Fatalf("phone withheld when contactable: %q", got.Driver.Phone)
	}
}
