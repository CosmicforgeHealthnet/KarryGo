package bookingusecases

import (
	"context"
	"errors"
	"testing"
	"time"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	bookingrepo "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/repositories"
)

// commerceCompletionRepo answers only what the commerce settlement path
// reads. Every other repository method is unused here.
type commerceCompletionRepo struct {
	bookingrepo.BookingRepository
	booking  bookingmodels.Booking
	parentID string
	vendors  []string
	executor bookingmodels.CommerceDeliveryExecutor
	found    bool
	execErr  error
	managed  bool
}

func (r *commerceCompletionRepo) GetByID(context.Context, string) (bookingmodels.Booking, error) {
	return r.booking, nil
}

func (r *commerceCompletionRepo) CommerceMissionScope(context.Context, string) (string, []string, bool, error) {
	return r.parentID, append([]string(nil), r.vendors...), true, nil
}

func (r *commerceCompletionRepo) ListCompletedCommerceBookings(context.Context, int) ([]string, error) {
	return nil, nil
}

func (r *commerceCompletionRepo) CommerceDeliveryExecution(context.Context, string) (bookingmodels.CommerceDeliveryExecutor, bool, error) {
	return r.executor, r.found, r.execErr
}

func (r *commerceCompletionRepo) IsOrganizationManaged(context.Context, string) (bool, error) {
	return r.managed, nil
}

type recordingCommerceSettlement struct {
	calls     []string
	executors []string
}

func (s *recordingCommerceSettlement) SetCommerceDeliveryExecutor(_ context.Context, vendorID string, executor bookingmodels.CommerceDeliveryExecutor) error {
	mode := "INDEPENDENT"
	if executor.Managed {
		mode = "MANAGED:" + executor.OrganizationID
	}
	s.executors = append(s.executors, vendorID+"/"+mode)
	return nil
}

func (s *recordingCommerceSettlement) ReleaseCommerceDelivery(_ context.Context, parentID, vendorID, providerID, completion string) error {
	s.calls = append(s.calls, parentID+"/"+vendorID+"/"+providerID+"/"+completion)
	return nil
}

type countingSettlementPayments struct{ settled int }

func (p *countingSettlementPayments) HoldFromWallet(context.Context, PaymentHoldInput) (string, error) {
	return "", nil
}
func (p *countingSettlementPayments) CreateCardIntent(context.Context, PaymentHoldInput, string) (string, string, error) {
	return "", "", nil
}
func (p *countingSettlementPayments) Settle(context.Context, string, string, time.Time) error {
	p.settled++
	return nil
}
func (p *countingSettlementPayments) Refund(context.Context, string, int64, string) error {
	return nil
}

func commerceSettlementFixture(executor bookingmodels.CommerceDeliveryExecutor, found bool, execErr error) (*BookingService, *recordingCommerceSettlement, *countingSettlementPayments) {
	providerID := "provider-a"
	reference := "pay-1"
	repo := &commerceCompletionRepo{
		booking: bookingmodels.Booking{
			ID: "booking-a", CustomerID: "customer-a", ProviderID: &providerID,
			Status: bookingmodels.StatusCompleted, PaymentMethod: bookingmodels.PaymentMethodWallet,
			PaymentStatus: bookingmodels.PaymentStatusHeld, PaymentIntentID: &reference,
		},
		parentID: "parent-a", vendors: []string{"vendor-a", "vendor-b"},
		executor: executor, found: found, execErr: execErr, managed: executor.Managed,
	}
	settlement := &recordingCommerceSettlement{}
	payments := &countingSettlementPayments{}
	service := &BookingService{
		bookings: repo, payments: payments, commerceSettlement: settlement,
		managedSettlement: ManagedSettlementConfig{Enabled: true},
	}
	return service, settlement, payments
}

func TestCommerceCompletionRecordsExecutorThenReleasesEachVendorOrder(t *testing.T) {
	service, settlement, _ := commerceSettlementFixture(bookingmodels.CommerceDeliveryExecutor{ProviderID: "provider-a"}, true, nil)
	service.settleOnComplete(context.Background(), "booking-a")
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/INDEPENDENT" || settlement.executors[1] != "vendor-b/INDEPENDENT" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/provider-a/booking-a" || settlement.calls[1] != "parent-a/vendor-b/provider-a/booking-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

// After a recovery replacement the provider recorded on the completed job did
// the work, not the provider the booking was first offered to.
func TestCommerceReleasePaysTheProviderOfTheCompletedJob(t *testing.T) {
	service, settlement, _ := commerceSettlementFixture(bookingmodels.CommerceDeliveryExecutor{ProviderID: "replacement-provider"}, true, nil)
	service.settleOnComplete(context.Background(), "booking-a")
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/replacement-provider/booking-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

// Section 12: a managed provider is never paid directly. The executor is
// recorded (closing the direct path) and the release is left to Fleet.
func TestManagedCommerceDeliveryIsNeverReleasedDirectly(t *testing.T) {
	service, settlement, payments := commerceSettlementFixture(bookingmodels.CommerceDeliveryExecutor{ProviderID: "provider-a", Managed: true, OrganizationID: "org-1", MembershipID: "mem-1"}, true, nil)
	service.settleOnComplete(context.Background(), "booking-a")
	if len(settlement.calls) != 0 || payments.settled != 0 {
		t.Fatalf("managed delivery was paid directly: releases=%v settles=%d", settlement.calls, payments.settled)
	}
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/MANAGED:org-1" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
}

// An unknown executor is deferred, never assumed independent.
func TestUnknownCommerceExecutorDefersTheRelease(t *testing.T) {
	for name, fixture := range map[string]struct {
		found bool
		err   error
	}{"not found": {false, nil}, "read failed": {false, errors.New("db down")}} {
		service, settlement, payments := commerceSettlementFixture(bookingmodels.CommerceDeliveryExecutor{}, fixture.found, fixture.err)
		booking, _ := service.bookings.GetByID(context.Background(), "booking-a")
		if err := service.settleCommerceDelivery(context.Background(), booking, "parent-a", []string{"vendor-a"}); err == nil {
			t.Fatalf("%s: commerce delivery settled with no known executor", name)
		}
		service.settleOnComplete(context.Background(), "booking-a")
		if len(settlement.calls) != 0 || len(settlement.executors) != 0 || payments.settled != 0 {
			t.Fatalf("%s: wallet was called: %v %v settles=%d", name, settlement.executors, settlement.calls, payments.settled)
		}
	}
}

// A commerce booking settles through the commerce release only; it must never
// also run the ordinary booking Settle (CompleteJob) path, even with a held
// booking payment, or the provider would be paid twice for the same job.
func TestCommerceBookingNeverTakesTheOrdinarySettlementPath(t *testing.T) {
	service, settlement, payments := commerceSettlementFixture(bookingmodels.CommerceDeliveryExecutor{ProviderID: "provider-a"}, true, nil)
	service.settleOnComplete(context.Background(), "booking-a")
	if payments.settled != 0 {
		t.Fatal("a commerce booking was also settled through the ordinary booking path")
	}
	if len(settlement.calls) != 2 {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}
