package goods

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/providercompat"
)

// memoryExecutorStore is first-writer-wins, like the repository.
type memoryExecutorStore struct {
	recorded *DeliveryExecutor
	readErr  error
	writes   int
}

func (m *memoryExecutorStore) RecordedCommerceExecutor(context.Context, string) (DeliveryExecutor, bool, error) {
	if m.readErr != nil {
		return DeliveryExecutor{}, false, m.readErr
	}
	if m.recorded == nil {
		return DeliveryExecutor{}, false, nil
	}
	return *m.recorded, true, nil
}

func (m *memoryExecutorStore) RecordCommerceExecutor(_ context.Context, _ string, executor DeliveryExecutor) (DeliveryExecutor, error) {
	m.writes++
	if m.recorded == nil {
		m.recorded = &executor
	}
	return *m.recorded, nil
}

type fakeCorporate struct {
	context providercompat.CorporateContext
	err     error
	calls   int
}

func (f *fakeCorporate) ReadCorporateContext(context.Context, string, string) (providercompat.CorporateContext, error) {
	f.calls++
	return f.context, f.err
}

type recordingSettlement struct {
	calls     []string
	executors []string
}

func (s *recordingSettlement) SetCommerceDeliveryExecutor(_ context.Context, vendorID string, executor DeliveryExecutor) error {
	mode := "INDEPENDENT"
	if executor.Managed {
		mode = "MANAGED:" + executor.OrganizationID
	}
	s.executors = append(s.executors, vendorID+"/"+mode)
	return nil
}

func (s *recordingSettlement) ReleaseCommerceDelivery(_ context.Context, parentID, vendorID, providerID, completion string) error {
	s.calls = append(s.calls, parentID+"/"+vendorID+"/"+providerID+"/"+completion)
	return nil
}

func completedMission(providerID string) Mission {
	return Mission{ID: "mission-a", ParentOrderRef: "parent-a", VendorOrderRefs: []string{"vendor-a", "vendor-b"}, ProviderID: providerID, Status: StatusCompleted}
}

func TestGoodsCompletionRecordsExecutorThenReleasesEachVendorOrder(t *testing.T) {
	store, settlement := &memoryExecutorStore{}, &recordingSettlement{}
	corporate := &fakeCorporate{context: providercompat.CorporateContext{IsManagedProvider: false}}
	if err := settleCommerceMission(context.Background(), completedMission("driver-a"), store, corporate, settlement); err != nil {
		t.Fatal(err)
	}
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/INDEPENDENT" || settlement.executors[1] != "vendor-b/INDEPENDENT" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/driver-a/mission-a" || settlement.calls[1] != "parent-a/vendor-b/driver-a/mission-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
	if store.recorded == nil || store.recorded.Managed {
		t.Fatalf("executor was not recorded as independent: %+v", store.recorded)
	}
}

// After a recovery replacement the mission's provider is the replacement
// driver, who did the work, and the release pays them.
func TestGoodsReleasePaysTheProviderOfTheCompletedMission(t *testing.T) {
	settlement := &recordingSettlement{}
	if err := settleCommerceMission(context.Background(), completedMission("replacement-driver"), &memoryExecutorStore{}, nil, settlement); err != nil {
		t.Fatal(err)
	}
	if len(settlement.calls) != 2 || settlement.calls[0] != "parent-a/vendor-a/replacement-driver/mission-a" {
		t.Fatalf("settlement calls=%v", settlement.calls)
	}
}

// Section 12: a managed provider is never paid directly. The executor is
// recorded (closing the direct path) and the release is left to Fleet.
func TestManagedGoodsDeliveryIsNeverReleasedDirectly(t *testing.T) {
	settlement := &recordingSettlement{}
	corporate := &fakeCorporate{context: providercompat.CorporateContext{IsManagedProvider: true, OrganizationID: "org-1", MembershipID: "mem-1"}}
	if err := settleCommerceMission(context.Background(), completedMission("driver-a"), &memoryExecutorStore{}, corporate, settlement); err != nil {
		t.Fatal(err)
	}
	if len(settlement.calls) != 0 {
		t.Fatalf("managed delivery was released directly: %v", settlement.calls)
	}
	if len(settlement.executors) != 2 || settlement.executors[0] != "vendor-a/MANAGED:org-1" {
		t.Fatalf("executor calls=%v", settlement.executors)
	}
}

// An unknown executor is deferred, never assumed independent.
func TestUnknownGoodsExecutorDefersTheRelease(t *testing.T) {
	for name, fixture := range map[string]struct {
		store     *memoryExecutorStore
		corporate *fakeCorporate
		provider  string
	}{
		"fleet unreachable":          {&memoryExecutorStore{}, &fakeCorporate{err: errors.New("fleet down")}, "driver-a"},
		"managed without binding":    {&memoryExecutorStore{}, &fakeCorporate{context: providercompat.CorporateContext{IsManagedProvider: true}}, "driver-a"},
		"record unreadable":          {&memoryExecutorStore{readErr: errors.New("db down")}, nil, "driver-a"},
		"mission names no provider":  {&memoryExecutorStore{}, nil, ""},
		"mission not completed (db)": {&memoryExecutorStore{readErr: ErrExecutorUnknown}, nil, "driver-a"},
	} {
		settlement := &recordingSettlement{}
		if err := settleCommerceMission(context.Background(), completedMission(fixture.provider), fixture.store, fixture.corporate, settlement); err == nil {
			t.Fatalf("%s: settled with no known executor", name)
		}
		if len(settlement.calls) != 0 || len(settlement.executors) != 0 {
			t.Fatalf("%s: wallet was called: %v %v", name, settlement.executors, settlement.calls)
		}
		if fixture.store.recorded != nil {
			t.Fatalf("%s: an executor was recorded: %+v", name, fixture.store.recorded)
		}
	}
}

// Once recorded the executor is fixed: a retry does not re-ask Fleet, so a
// later membership change cannot rewrite who did the work.
func TestRecordedGoodsExecutorIsReusedOnRetry(t *testing.T) {
	store := &memoryExecutorStore{recorded: &DeliveryExecutor{ProviderID: "driver-a", Managed: true, OrganizationID: "org-1", MembershipID: "mem-1"}}
	corporate := &fakeCorporate{context: providercompat.CorporateContext{IsManagedProvider: false}}
	settlement := &recordingSettlement{}
	if err := settleCommerceMission(context.Background(), completedMission("driver-a"), store, corporate, settlement); err != nil {
		t.Fatal(err)
	}
	if corporate.calls != 0 || store.writes != 0 || len(settlement.calls) != 0 {
		t.Fatalf("recorded executor was not reused: fleet=%d writes=%d releases=%v", corporate.calls, store.writes, settlement.calls)
	}
}

// A Taxi Goods mission settles through the commerce release only. The goods
// package must never reach the passenger booking settlement (CompleteJob),
// or the driver would be paid twice for the same delivery.
func TestGoodsNeverTakesTheOrdinaryBookingSettlementPath(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, file := range files {
		if strings.HasSuffix(file, "_test.go") {
			continue
		}
		raw, readErr := os.ReadFile(file)
		if readErr != nil {
			t.Fatal(readErr)
		}
		source := string(raw)
		for _, forbidden := range []string{".CompleteJob(", ".CompleteJobAt(", "features/booking/usecases"} {
			if strings.Contains(source, forbidden) {
				t.Fatalf("%s references %q: goods must settle only through the commerce release", file, forbidden)
			}
		}
	}
}
