package request

import (
	"context"
	"errors"
	"testing"
	"time"
)

// penaltyRepository adds cancellation history to the in-memory repository.
type penaltyRepository struct {
	*fakeRepository
	penalised []string
	err       error
	since     time.Time
	threshold int
}

func (r *penaltyRepository) FrequentCancellers(_ context.Context, _ []string, since time.Time, threshold int) ([]string, error) {
	r.since, r.threshold = since, threshold
	return r.penalised, r.err
}

func notifiedProviders(repo *fakeRepository) map[string]bool {
	out := map[string]bool{}
	for _, inbox := range repo.inboxes {
		out[inbox.ProviderID] = true
	}
	return out
}

func TestFirstRoundLeavesOutFrequentCancellers(t *testing.T) {
	now := time.Date(2026, 10, 26, 12, 0, 0, 0, time.UTC)
	cases := []struct {
		name      string
		penalised []string
		err       error
		want      []string
	}{
		{"penalised rider skipped", []string{"rider-b"}, nil, []string{"rider-a", "rider-c"}},
		{"no penalties", nil, nil, []string{"rider-a", "rider-b", "rider-c"}},
		{"everyone penalised still gets the offer", []string{"rider-a", "rider-b", "rider-c"}, nil, []string{"rider-a", "rider-b", "rider-c"}},
		{"history failure never blocks the offer", nil, errors.New("database down"), []string{"rider-a", "rider-b", "rider-c"}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			repo := &penaltyRepository{fakeRepository: newFakeRepository(), penalised: tc.penalised, err: tc.err}
			finder := fakeNearbyFinder{providers: []NearbyProvider{{ProviderID: "rider-a"}, {ProviderID: "rider-b"}, {ProviderID: "rider-c"}}}
			service := NewService(repo, nil, finder, &fakeNotificationSender{}, nil, &fakeTaskEnqueuer{}, Config{CancelPenaltyThreshold: 3, CancelPenaltyWindow: 7 * 24 * time.Hour})
			service.now = func() time.Time { return now }
			if _, err := service.StartBroadcast(context.Background(), validBookingEvent()); err != nil {
				t.Fatal(err)
			}
			got := notifiedProviders(repo.fakeRepository)
			if len(got) != len(tc.want) {
				t.Fatalf("notified %v, want %v", got, tc.want)
			}
			for _, id := range tc.want {
				if !got[id] {
					t.Fatalf("notified %v, want %v", got, tc.want)
				}
			}
			if repo.threshold != 3 || !repo.since.Equal(now.Add(-7*24*time.Hour)) {
				t.Fatalf("history asked for threshold=%d since=%v", repo.threshold, repo.since)
			}
		})
	}
}
