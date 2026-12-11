package orders

import (
	"context"
	"testing"
)

func TestSubmitReviewRefusesARatingOutsideOneToFive(t *testing.T) {
	service := &Service{}
	for _, rating := range []int{0, 6, -1} {
		if _, err := service.SubmitReview(context.Background(), "customer", "order", SubmitReviewInput{Rating: rating}); err == nil {
			t.Fatalf("rating %d was accepted", rating)
		}
	}
}

func TestSubmitReviewRefusesALongComment(t *testing.T) {
	long := make([]byte, 1001)
	for i := range long {
		long[i] = 'a'
	}
	if _, err := (&Service{}).SubmitReview(context.Background(), "customer", "order", SubmitReviewInput{Rating: 5, Comment: string(long)}); err == nil {
		t.Fatal("a 1001-character comment was accepted")
	}
}
