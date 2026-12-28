package bookinghttp

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	providerprofilemodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

const (
	ownerID   = "customer-owner"
	bookingID = "booking-1"
)

type fakeBookings struct{ booking bookingmodels.PublicBooking }

func (f fakeBookings) GetBooking(_ context.Context, id, customerID string) (bookingmodels.PublicBooking, error) {
	if id != f.booking.ID || customerID != ownerID {
		return bookingmodels.PublicBooking{}, apperrors.NotFound("Booking not found.", nil)
	}
	return f.booking, nil
}

type fakeProviders struct{}

func (fakeProviders) GetByID(_ context.Context, id string) (providerauthmodels.Provider, error) {
	return providerauthmodels.Provider{ID: id, FirstName: "Emeka", Phone: "+2348011111001"}, nil
}

type fakeTrucks struct{}

func (fakeTrucks) GetByIDAnywhere(_ context.Context, id string) (providerprofilemodels.Truck, error) {
	return providerprofilemodels.Truck{ID: id, PlateNumber: "EKY232GY"}, nil
}

func assignmentEngine(t *testing.T, status string) (*gin.Engine, *sharedauth.TokenSigner) {
	t.Helper()
	providerID, truckID := "provider-1", "truck-1"
	h := &BookingHandler{
		bookings:     fakeBookings{booking: bookingmodels.PublicBooking{ID: bookingID, Status: status, ProviderID: &providerID, TruckID: &truckID}},
		providerRepo: fakeProviders{},
		truckRepo:    fakeTrucks{},
	}
	signer := sharedauth.NewTokenSigner([]byte("hauling-customer-test-secret"))
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	group := engine.Group("/customer")
	group.Use(sharedauth.BearerMiddleware(signer, "customer", "customer"))
	group.GET("/bookings/:id/provider", h.GetBookingProvider)
	group.GET("/bookings/:id/truck", h.GetBookingTruck)
	return engine, signer
}

func getAs(t *testing.T, engine *gin.Engine, signer *sharedauth.TokenSigner, subject, path string) (int, map[string]any) {
	t.Helper()
	token, err := signer.Sign(sharedauth.Claims{Subject: subject, Role: "customer", Service: "customer",
		SessionID: "s", ExpiresAt: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodGet, path, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	engine.ServeHTTP(rec, req)
	var out struct {
		Data map[string]any `json:"data"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out.Data
}

func TestBookingAssignmentForeignCustomerGetsNotFound(t *testing.T) {
	engine, signer := assignmentEngine(t, bookingmodels.StatusAccepted)
	for _, path := range []string{"/customer/bookings/" + bookingID + "/provider", "/customer/bookings/" + bookingID + "/truck"} {
		if status, _ := getAs(t, engine, signer, "someone-else", path); status != http.StatusNotFound {
			t.Fatalf("%s: foreign customer got %d, want 404", path, status)
		}
	}
}

func TestBookingAssignmentOwnerSeesTruck(t *testing.T) {
	engine, signer := assignmentEngine(t, bookingmodels.StatusAccepted)
	status, data := getAs(t, engine, signer, ownerID, "/customer/bookings/"+bookingID+"/truck")
	if status != http.StatusOK || data["plate_number"] != "EKY232GY" {
		t.Fatalf("got %d %v", status, data)
	}
}

func TestBookingProviderPhoneOnlyDuringActiveTrip(t *testing.T) {
	cases := map[string]bool{
		bookingmodels.StatusAwaitingAcceptance: false,
		bookingmodels.StatusAccepted:           true,
		bookingmodels.StatusEnRouteDelivery:    true,
		bookingmodels.StatusDelivered:          true,
		bookingmodels.StatusCompleted:          false,
		bookingmodels.StatusCancelled:          false,
	}
	for bookingStatus, visible := range cases {
		engine, signer := assignmentEngine(t, bookingStatus)
		status, data := getAs(t, engine, signer, ownerID, "/customer/bookings/"+bookingID+"/provider")
		if status != http.StatusOK {
			t.Fatalf("%s: got %d", bookingStatus, status)
		}
		if got := data["phone"] != ""; got != visible {
			t.Fatalf("%s: phone %q, visible want %v", bookingStatus, data["phone"], visible)
		}
		if data["first_name"] != "Emeka" {
			t.Fatalf("%s: unexpected shape %v", bookingStatus, data)
		}
	}
}
