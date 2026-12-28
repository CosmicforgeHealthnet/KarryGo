package bookingusecases

import (
	"context"
	"errors"
	"net/http"
	"testing"

	bookingmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/models"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/walletclient"
)

func assignedDriverService(status bookingmodels.Status) (*BookingService, *fakeBookingRepo) {
	repo := newFakeBookingRepo()
	provider := "provider-1"
	repo.byID["booking-1"] = bookingmodels.Booking{
		ID: "booking-1", CustomerID: "customer-1", ProviderID: &provider, Status: status,
	}
	rating := 4.8
	repo.driver = &bookingmodels.AssignedDriver{
		FirstName: "Emeka", LastName: "Okafor", PhotoURL: "https://cdn/p.jpg", Rating: &rating,
		Phone: "+2348011111001", Make: "Toyota", Model: "Corolla", Colour: "Silver",
		Plate: "LAG123AB", VehicleClass: "economy",
	}
	return NewBookingService(Options{Bookings: repo, OperationalState: fakeOperationalState{}}), repo
}

func TestGetAssignedDriver_OtherCustomerGets404(t *testing.T) {
	svc, _ := assignedDriverService(bookingmodels.StatusAccepted)
	_, err := svc.GetAssignedDriver(context.Background(), "booking-1", "customer-2")
	if errCode(t, err) != apperrors.CodeNotFound {
		t.Fatalf("want not_found for a booking the caller does not own, got %v", err)
	}
}

func TestGetAssignedDriver_PendingOfferIsNotAnAssignment(t *testing.T) {
	svc, _ := assignedDriverService(bookingmodels.StatusAwaitingAccept)
	_, err := svc.GetAssignedDriver(context.Background(), "booking-1", "customer-1")
	if errCode(t, err) != apperrors.CodeNotFound {
		t.Fatalf("want not_found while the offer is outstanding, got %v", err)
	}
}

func TestGetAssignedDriver_PhoneOnlyWhileActive(t *testing.T) {
	cases := []struct {
		status    bookingmodels.Status
		wantPhone bool
	}{
		{bookingmodels.StatusAccepted, true},
		{bookingmodels.StatusInProgress, true},
		{bookingmodels.StatusCompleted, false},
	}
	for _, tc := range cases {
		svc, _ := assignedDriverService(tc.status)
		got, err := svc.GetAssignedDriver(context.Background(), "booking-1", "customer-1")
		if err != nil {
			t.Fatalf("%s: %v", tc.status, err)
		}
		if (got.Driver.Phone != "") != tc.wantPhone {
			t.Errorf("%s: phone = %q, want shown=%v", tc.status, got.Driver.Phone, tc.wantPhone)
		}
		if got.Driver.DisplayName != "Emeka O." || got.Vehicle.Plate != "LAG123AB" {
			t.Errorf("%s: unexpected identity %+v", tc.status, got)
		}
	}
}

func TestOutcomeReason(t *testing.T) {
	str := func(s string) *string { return &s }
	cases := []struct {
		booking bookingmodels.Booking
		want    bookingmodels.OutcomeReason
	}{
		{bookingmodels.Booking{Status: bookingmodels.StatusUnmatched, CancelReason: str(bookingmodels.UnmatchedReasonPaymentFailed)}, bookingmodels.OutcomePaymentFailed},
		{bookingmodels.Booking{Status: bookingmodels.StatusUnmatched, CancelReason: str(bookingmodels.UnmatchedReasonNoDriver)}, bookingmodels.OutcomeNoDriverAvailable},
		{bookingmodels.Booking{Status: bookingmodels.StatusCancelled, CancelledBy: str("customer"), CancelReason: str("changed plans")}, bookingmodels.OutcomeCustomerCancelled},
		{bookingmodels.Booking{Status: bookingmodels.StatusCancelled, CancelledBy: str("customer"), CancelReason: str("search_timeout")}, bookingmodels.OutcomeSearchTimeout},
		{bookingmodels.Booking{Status: bookingmodels.StatusCancelled, CancelledBy: str("provider")}, bookingmodels.OutcomeDriverCancelled},
		{bookingmodels.Booking{Status: bookingmodels.StatusInProgress}, ""},
		{bookingmodels.Booking{Status: bookingmodels.StatusCompleted}, ""},
	}
	for _, tc := range cases {
		if got := tc.booking.Public().OutcomeReason; got != tc.want {
			t.Errorf("%s: outcome_reason = %q, want %q", tc.booking.Status, got, tc.want)
		}
	}
}

func TestIsDefinitiveRefusal(t *testing.T) {
	if !isDefinitiveRefusal(&walletclient.RequestError{Status: http.StatusConflict}) {
		t.Error("insufficient balance (409) must end the search")
	}
	if isDefinitiveRefusal(&walletclient.RequestError{Status: http.StatusServiceUnavailable}) {
		t.Error("a wallet outage must not end the search")
	}
	if isDefinitiveRefusal(errors.New("connection reset")) {
		t.Error("a transport error has an unknown outcome")
	}
}
