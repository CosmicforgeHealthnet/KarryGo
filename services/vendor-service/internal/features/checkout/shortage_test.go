package checkout

import (
	"context"
	"testing"
)

// shortageStock is a StockAuthority that can say what is left per item.
type shortageStock struct {
	StockAuthority
	left map[string]int64
}

func (s shortageStock) Available(_ context.Context, _, _, itemID string) (int64, error) {
	return s.left[itemID], nil
}

func TestRefusedReservationNamesTheShortLines(t *testing.T) {
	service := &Service{stock: shortageStock{left: map[string]int64{
		"milk":  1,
		"bread": 0,
		"rice":  9,
	}}}
	group := Group{BusinessID: "b", BranchID: "br", Lines: []Line{
		{ID: "l-milk", InventoryItemRef: "milk", ReservationBasis: BasisSellUnit, ReservationQuantity: 17},
		{ID: "l-bread", InventoryItemRef: "bread", ReservationBasis: BasisSellUnit, ReservationQuantity: 2},
		{ID: "l-rice", InventoryItemRef: "rice", ReservationBasis: BasisSellUnit, ReservationQuantity: 3},
		{ID: "l-untracked", ReservationBasis: BasisNone, ReservationQuantity: 5},
	}}
	got := service.lineShortages(context.Background(), group)
	want := map[string]string{"l-milk": "Only 1 left", "l-bread": "Out of stock"}
	if len(got) != len(want) {
		t.Fatalf("shortages = %v, want %v", got, want)
	}
	for line, detail := range want {
		if got[line] != detail {
			t.Fatalf("%s = %q, want %q", line, got[line], detail)
		}
	}
}

func TestShortagesNeedAStockReader(t *testing.T) {
	service := &Service{stock: nil}
	if got := service.lineShortages(context.Background(), Group{Lines: []Line{{ID: "x", InventoryItemRef: "x", ReservationBasis: BasisSellUnit, ReservationQuantity: 1}}}); got != nil {
		t.Fatalf("without a reader nothing is named: %v", got)
	}
}
