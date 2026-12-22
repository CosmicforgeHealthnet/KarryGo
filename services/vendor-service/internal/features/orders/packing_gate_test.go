package orders

import (
	"errors"
	"testing"
)

func TestPickingCompleteRequiresAResultForEveryLine(t *testing.T) {
	recorded := ShopPickingLine{HasOutcome: true, State: PickingBlocked}
	found := ShopPickingLine{State: PickingComplete}
	pending := ShopPickingLine{State: "PENDING"}

	if err := pickingComplete(nil); err != nil {
		t.Fatalf("no lines (food order) must pass, got %v", err)
	}
	if err := pickingComplete([]ShopPickingLine{recorded, found}); err != nil {
		t.Fatalf("every line has a result, got %v", err)
	}
	if err := pickingComplete([]ShopPickingLine{found, pending}); !errors.Is(err, ErrPickingIncomplete) {
		t.Fatalf("an unrecorded line must block packing, got %v", err)
	}
}

func TestPickingIncompleteIsAClearConflict(t *testing.T) {
	err := orderHTTPError(ErrPickingIncomplete)
	if err == nil || !errors.Is(err, ErrPickingIncomplete) {
		t.Fatalf("expected a wrapped picking error, got %v", err)
	}
}
