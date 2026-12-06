package orders

import (
	"context"
	"errors"
	"testing"
	"time"
)

type cancellationProductionBridge struct{ calls []string }

func (b *cancellationProductionBridge) ActivateVendorOrderSystem(context.Context, string) error {
	return nil
}
func (b *cancellationProductionBridge) CancelVendorOrderSystem(_ context.Context, id string) error {
	b.calls = append(b.calls, id)
	return errors.New("production temporarily unavailable")
}

func TestTerminalOrderHandsCancellationToProductionWithoutUndoingCommit(t *testing.T) {
	for _, status := range []VendorStatus{VendorStatusCancelled, VendorStatusRejected, VendorStatusCompleted, VendorStatusPreparing} {
		t.Run(string(status), func(t *testing.T) {
			bridge := &cancellationProductionBridge{}
			s := &Service{production: bridge, now: time.Now}
			order := VendorOrder{ID: "vendor-order", Status: status}
			parent := ParentOrder{ID: "parent-order"}
			got, gotParent, err := s.afterTransition(context.Background(), order, parent, VendorStatusSentToVendor)
			if err != nil || got.ID != order.ID || got.Status != status || gotParent.ID != parent.ID {
				t.Fatalf("committed transition changed: %+v %+v %v", got, gotParent, err)
			}
			want := 0
			if status == VendorStatusCancelled || status == VendorStatusRejected {
				want = 1
			}
			if len(bridge.calls) != want {
				t.Fatalf("production handoffs=%d, want %d", len(bridge.calls), want)
			}
		})
	}
}
