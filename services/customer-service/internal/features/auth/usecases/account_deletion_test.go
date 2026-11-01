package authusecases

import (
	"context"
	"errors"
	"net/http"
	"testing"

	"cosmicforge/logistics/shared/go/apperrors"
)

type fakeDeletions struct {
	deleted map[string]bool
	err     error
}

func (f *fakeDeletions) DeleteAccount(_ context.Context, customerID string) (bool, error) {
	if f.err != nil {
		return false, f.err
	}
	if f.deleted[customerID] {
		return false, nil
	}
	f.deleted[customerID] = true
	return true, nil
}

func TestDeleteAccountIsIdempotent(t *testing.T) {
	deletions := &fakeDeletions{deleted: map[string]bool{}}
	service := NewAuthService(Options{Deletions: deletions})

	for i := 0; i < 2; i++ {
		if err := service.DeleteAccount(context.Background(), "customer-1"); err != nil {
			t.Fatalf("DeleteAccount() call %d error = %v", i+1, err)
		}
	}
	if !deletions.deleted["customer-1"] {
		t.Fatal("expected the customer to be deleted")
	}
}

func TestDeleteAccountHidesStorageFailure(t *testing.T) {
	service := NewAuthService(Options{Deletions: &fakeDeletions{err: errors.New("connection reset")}})

	err := service.DeleteAccount(context.Background(), "customer-1")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Status != http.StatusInternalServerError {
		t.Fatalf("expected internal app error, got %v", err)
	}
}

func TestDeleteAccountUnavailableWithoutRepository(t *testing.T) {
	err := NewAuthService(Options{}).DeleteAccount(context.Background(), "customer-1")
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Status != http.StatusServiceUnavailable {
		t.Fatalf("expected unavailable app error, got %v", err)
	}
}
