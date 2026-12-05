package orders

import "testing"

func TestPlatformRiderChatFollowsDispatch(t *testing.T) {
	rider := platformRiderFacts{ProviderRef: "5f0c2c3e-1c2b-4c8e-9d41-0b6c7a1e2f33", ProviderFirstName: "Tunde"}
	none := platformRiderFacts{}
	cases := []struct {
		event string
		facts platformRiderFacts
		want  riderChatMove
	}{
		{"PROVIDER_ASSIGNED", rider, riderChatAssert},
		{"PROVIDER_REASSIGNED", rider, riderChatAssert},
		{"PROVIDER_REASSIGNED", none, riderChatVacate}, // dropped out: off the chats until the next rider
		{"PROVIDER_ARRIVED", rider, riderChatKeep},
		{"PICKED_UP", rider, riderChatKeep},
		{"DELIVERING", rider, riderChatKeep},
		{"RETURNING", rider, riderChatKeep},
		{"DELIVERED", none, riderChatCloseCompleted},
		{"DELIVERY_FAILED", none, riderChatCloseCancelled},
		{"provider_assigned", rider, riderChatAssert},
	}
	for _, c := range cases {
		if got := platformRiderChatAction(c.event, c.facts); got != c.want {
			t.Errorf("%s with rider %q: %d, want %d", c.event, c.facts.ProviderRef, got, c.want)
		}
	}
}

func TestPlatformRiderName(t *testing.T) {
	for in, want := range map[string]string{"Tunde": "Tunde", "": "Your rider", "  ": "Your rider", "08031234567": "Your rider"} {
		if got := platformRiderName(in); got != want {
			t.Errorf("%q = %q, want %q", in, got, want)
		}
	}
}
