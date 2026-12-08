package marketplace

import (
	"testing"
	"time"
)

func TestClaimedEventsDeliverPickupBeforeCompletion(t *testing.T) {
	now := time.Now()
	rows := []OutboxRow{
		{ID: "completed", AggregateID: "mission", AggregateVersion: 8, CreatedAt: now.Add(time.Second)},
		{ID: "pickup", AggregateID: "mission", AggregateVersion: 7, CreatedAt: now},
		{ID: "assigned", AggregateID: "mission", AggregateVersion: 3, CreatedAt: now.Add(-time.Second)},
	}
	orderOutboxRows(rows)
	if rows[0].ID != "assigned" || rows[1].ID != "pickup" || rows[2].ID != "completed" {
		t.Fatalf("events reordered: %+v", rows)
	}
}
func TestSameTransactionVersionsRemainOrdered(t *testing.T) {
	now := time.Now()
	rows := []OutboxRow{{ID: "a", AggregateID: "mission", AggregateVersion: 8, CreatedAt: now}, {ID: "z", AggregateID: "mission", AggregateVersion: 7, CreatedAt: now}}
	orderOutboxRows(rows)
	if rows[0].AggregateVersion != 7 {
		t.Fatal("completion overtook pickup")
	}
}
