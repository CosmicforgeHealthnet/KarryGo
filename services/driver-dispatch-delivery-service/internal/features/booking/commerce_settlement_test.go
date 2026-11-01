package booking

import (
	"context"
	"errors"
	"testing"
	"time"
)

type commerceCompletionRepo struct {
	*fakeRepo
	parentID string
	vendors  []string
	executor CommerceDeliveryExecutor
	found    bool
	execErr  error
}

func (r *commerceCompletionRepo) CommerceMissionScope(context.Context, string) (string, []string, bool, error) {
	return r.parentID, append([]string(nil), r.vendors...), true, nil
}

func (r *commerceCompletionRepo) CommerceDeliveryExecution(context.Context, string) (CommerceDeliveryExecutor, bool, error) {
	return r.executor, r.found, r.execErr
}

type recordingCommerceSettlement struct {
	calls     []string
	executors []string
}

func (s *recordingCommerceSettlement) SetCommerceDeliveryExecutor(_ context.Context, vendorID string, executor CommerceDeliveryExecutor) error {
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

func commerceSettlementFixture(executor CommerceDeliveryExecutor, found bool, execErr error) (*Service, *recordingCommerceSettlement) {
	base := newFakeRepo()
	base.bookings["booking-a"] = &Booking{ID: "booking-a", CustomerID: "customer-a", ProviderID: "provider-a", Status: StatusAccepted, PaymentStatus: PaymentPaid}
	repo := &commerceCompletionRepo{fakeRepo: base, parentID: "parent-a", vendors: []string{"vendor-a", "vendor-b"}, executor: executor, found: found, execErr: execErr}
	settlement := &recordingCommerceSettlement{}
	return NewService(repo, nil, nil, nil, nil, nil, 10).WithCommerceSettlement(settlement), settlement
}

func TestCommerceTripCompletionSettlesEachProviderAllocationOncePerStableScope(t *testing.T) {
	service, settlement := commerceSettlementFixture(CommerceDeliveryExecutor{ProviderID: "provider-a"}, true, nil)
	if err := service.HandleTripCompleted(context.Background(), "booking-a", time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/INDEPENDENT" || settlement.executors[1] != "vendor-b/INDEPENDENT" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/provider-a/booking-a" || settlement.calls[1] != "parent-a/vendor-b/provider-a/booking-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

// After a replacement the rider of the completed trip did the work, not the
// booking's first rider.
func TestCommerceReleasePaysTheRiderOfTheCompletedTrip(t *testing.T) {
	service, settlement := commerceSettlementFixture(CommerceDeliveryExecutor{ProviderID: "replacement-rider"}, true, nil)
	if err := service.HandleTripCompleted(context.Background(), "booking-a", time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/replacement-rider/booking-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

// Section 12: a managed rider is never paid directly. The executor is recorded
// (closing the direct path) and the release is left to Fleet.
func TestManagedCommerceDeliveryIsNeverReleasedDirectly(t *testing.T) {
	service, settlement := commerceSettlementFixture(CommerceDeliveryExecutor{ProviderID: "provider-a", Managed: true, OrganizationID: "org-1", MembershipID: "mem-1"}, true, nil)
	if err := service.HandleTripCompleted(context.Background(), "booking-a", time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	if len(settlement.calls) != 0 {
		t.Fatalf("managed delivery was released directly: %v", settlement.calls)
	}
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/MANAGED:org-1" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
}

// An unknown executor is retried, never assumed independent.
func TestUnknownCommerceExecutorDefersTheRelease(t *testing.T) {
	for name, fixture := range map[string]struct {
		found bool
		err   error
	}{"not found": {false, nil}, "read failed": {false, errors.New("db down")}} {
		service, settlement := commerceSettlementFixture(CommerceDeliveryExecutor{}, fixture.found, fixture.err)
		if err := service.HandleTripCompleted(context.Background(), "booking-a", time.Now().UTC()); err == nil {
			t.Fatalf("%s: completion settled with no known executor", name)
		}
		if len(settlement.calls) != 0 || len(settlement.executors) != 0 {
			t.Fatalf("%s: wallet was called: %v %v", name, settlement.executors, settlement.calls)
		}
	}
}

// A commerce booking settles through the commerce release only; it must never
// also run the ordinary booking CompleteJob path (the rider would be paid
// twice for the same trip).
func TestCommerceBookingNeverTakesTheOrdinarySettlementPath(t *testing.T) {
	base := newFakeRepo()
	base.bookings["booking-a"] = &Booking{ID: "booking-a", CustomerID: "customer-a", ProviderID: "provider-a", Status: StatusAccepted, PaymentStatus: PaymentHeld}
	repo := &commerceCompletionRepo{fakeRepo: base, parentID: "parent-a", vendors: []string{"vendor-a"}, executor: CommerceDeliveryExecutor{ProviderID: "provider-a"}, found: true}
	settlement := &recordingCommerceSettlement{}
	payments := &countingSettlementPayments{}
	service := NewService(repo, nil, nil, nil, payments, nil, 10).WithCommerceSettlement(settlement)
	if err := service.HandleTripCompleted(context.Background(), "booking-a", time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	if payments.completed != 0 {
		t.Fatal("a commerce booking was also settled through CompleteJob")
	}
	if len(settlement.calls) != 1 {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

type countingSettlementPayments struct{ completed int }

func (p *countingSettlementPayments) Hold(context.Context, string, string, int64) (string, error) {
	return "", nil
}
func (p *countingSettlementPayments) AssignProvider(context.Context, string, string) error {
	return nil
}
func (p *countingSettlementPayments) Refund(context.Context, string, string, int64, string, string, string) error {
	return nil
}
func (p *countingSettlementPayments) CompleteSettlement(context.Context, string, time.Time) error {
	p.completed++
	return nil
}
