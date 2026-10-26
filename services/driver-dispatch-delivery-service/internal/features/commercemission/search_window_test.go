package commercemission

import (
	"context"
	"testing"
	"time"

	requestfeature "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/request"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
)

func TestEvaluateSearch(t *testing.T) {
	now := time.Date(2026, 10, 26, 12, 0, 0, 0, time.UTC)
	created := now.Add(-2 * time.Minute)
	past, future := now.Add(-time.Second), now.Add(time.Minute)
	first, replacement := 5*time.Minute, 10*time.Minute

	cases := []struct {
		name         string
		fact         runtimeFact
		wantAction   searchAction
		wantDeadline time.Time
		wantReason   string
	}{
		{
			name:         "first search opens window from creation",
			fact:         runtimeFact{State: "SEARCHING", BroadcastStatus: "broadcasting", CreatedAt: created},
			wantAction:   searchStampDeadline,
			wantDeadline: created.Add(first),
			wantReason:   ReasonNoProviderFound,
		},
		{
			name:         "replacement search opens window from now",
			fact:         runtimeFact{State: "RETRYING", BroadcastStatus: "broadcasting", CreatedAt: created, EverAssigned: true},
			wantAction:   searchStampDeadline,
			wantDeadline: now.Add(replacement),
			wantReason:   ReasonReplacementNotFound,
		},
		{
			name:         "expired first search",
			fact:         runtimeFact{State: "QUEUED", BroadcastStatus: "no_provider_found", SearchDeadlineAt: &past},
			wantAction:   searchExpire,
			wantDeadline: past,
			wantReason:   ReasonNoProviderFound,
		},
		{
			name:         "expired replacement search",
			fact:         runtimeFact{State: "RETRYING", BroadcastStatus: "broadcasting", SearchDeadlineAt: &past, EverAssigned: true},
			wantAction:   searchExpire,
			wantDeadline: past,
			wantReason:   ReasonReplacementNotFound,
		},
		{
			name:         "window still open",
			fact:         runtimeFact{State: "SEARCHING", BroadcastStatus: "broadcasting", SearchDeadlineAt: &future},
			wantAction:   searchNone,
			wantDeadline: future,
			wantReason:   ReasonNoProviderFound,
		},
		{
			name:       "accepted broadcast is never expired",
			fact:       runtimeFact{State: "SEARCHING", BroadcastStatus: "accepted", SearchDeadlineAt: &past},
			wantAction: searchNone,
		},
		{
			name:       "assigned mission is not searching",
			fact:       runtimeFact{State: "ASSIGNED", SearchDeadlineAt: &past},
			wantAction: searchNone,
		},
		{
			name:       "rider holding goods is not expired",
			fact:       runtimeFact{State: "REPLACEMENT_REQUIRED", BroadcastStatus: "broadcasting", SearchDeadlineAt: &past, EverAssigned: true},
			wantAction: searchNone,
		},
		{
			name:       "receiver reschedule is not expired",
			fact:       runtimeFact{State: "RESCHEDULED", SearchDeadlineAt: &past},
			wantAction: searchNone,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			action, deadline, reason := evaluateSearch(tc.fact, now, first, replacement)
			if action != tc.wantAction {
				t.Fatalf("action = %v, want %v", action, tc.wantAction)
			}
			if tc.wantAction == searchNone && tc.wantReason == "" {
				return
			}
			if !deadline.Equal(tc.wantDeadline) || reason != tc.wantReason {
				t.Fatalf("deadline/reason = %v/%s, want %v/%s", deadline, reason, tc.wantDeadline, tc.wantReason)
			}
		})
	}
}

func TestWithSearchWindowsKeepsDefaultsForNonPositive(t *testing.T) {
	s := (&MultiStopMissionService{}).WithSearchWindows(0, -time.Second)
	if s.firstSearchWindow != 0 || s.replacementSearchWindow != 0 {
		t.Fatalf("non-positive windows must leave defaults in place, got %v/%v", s.firstSearchWindow, s.replacementSearchWindow)
	}
	s.WithSearchWindows(2*time.Minute, 4*time.Minute)
	if s.firstSearchWindow != 2*time.Minute || s.replacementSearchWindow != 4*time.Minute {
		t.Fatalf("windows = %v/%v", s.firstSearchWindow, s.replacementSearchWindow)
	}
}

type capturingBroadcast struct{ events []requestfeature.BookingDispatchCreatedEvent }

func (c *capturingBroadcast) StartBroadcast(_ context.Context, event requestfeature.BookingDispatchCreatedEvent) (requestfeature.RequestBroadcast, error) {
	c.events = append(c.events, event)
	return requestfeature.RequestBroadcast{}, nil
}

func TestEnsureBroadcastOffersReplacementsWithPriority(t *testing.T) {
	now := time.Date(2026, 10, 26, 12, 0, 0, 0, time.UTC)
	_, request, _ := missionV1Fixture(now)
	cases := []struct {
		state      string
		priority   bool
		wantOffer  bool
		wantRadius float64
	}{
		{"SEARCHING", false, true, 0},
		{"RETRYING", false, true, 0},
		{"RETRYING", true, true, DefaultPriorityRadiusKM},
		{"REPLACEMENT_REQUIRED", true, true, DefaultPriorityRadiusKM},
		{"ASSIGNED", true, false, 0},
		{"EXHAUSTED", false, false, 0},
	}
	for _, tc := range cases {
		t.Run(tc.state, func(t *testing.T) {
			broadcast := &capturingBroadcast{}
			service := NewMultiStopMission(MultiStopMissionOptions{Broadcast: broadcast, Now: func() time.Time { return now }})
			mission := dispatchcommerce.Mission{BookingRef: "booking-1", State: tc.state}
			if err := service.ensureBroadcast(context.Background(), request, mission, 1000, "NGN", false, tc.priority); err != nil {
				t.Fatal(err)
			}
			if offered := len(broadcast.events) == 1; offered != tc.wantOffer {
				t.Fatalf("offered=%v, want %v", offered, tc.wantOffer)
			}
			if tc.wantOffer && broadcast.events[0].InitialRadiusKM != tc.wantRadius {
				t.Fatalf("radius=%v, want %v", broadcast.events[0].InitialRadiusKM, tc.wantRadius)
			}
		})
	}
}
