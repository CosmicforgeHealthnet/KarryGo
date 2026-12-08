package booking

import (
	"context"
	"cosmicforge/logistics/shared/go/apperrors"
	"github.com/google/uuid"
	"testing"
)

func TestShopPickupCannotBeVerifiedByRecipient(t *testing.T) {
	for _, kind := range []string{"commerce", "commerce_manifest"} {
		t.Run(kind, func(t *testing.T) {
			repo := newFakeRepo()
			id, owner := uuid.NewString(), uuid.NewString()
			repo.bookings[id] = &Booking{ID: id, CustomerID: owner, Status: StatusAccepted, PackageType: kind}
			service := NewService(repo, nil, nil, nil, nil, &noopEvents{}, 10)
			_, err := service.VerifyDriverAtPickup(context.Background(), owner, id, "123456")
			if err == nil || apperrors.From(err).Status != 403 {
				t.Fatalf("expected source-owned pickup restriction, got %v", err)
			}
		})
	}
}
