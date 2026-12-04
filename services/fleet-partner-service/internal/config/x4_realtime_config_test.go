package config

import "testing"

// TestX4RealtimeAudiencesNeedDeliveryAndNotificationClient pins the X4 rule:
// realtime publication rides the event-delivery worker and calls
// notification-service, so enabling it without either is refused at boot.
func TestX4RealtimeAudiencesNeedDeliveryAndNotificationClient(t *testing.T) {
	cfg := validConfig()
	cfg.RealtimeAudiencesEnabled = true
	cfg.RealtimeEventPatterns = []string{"assignment.*"}
	if err := cfg.Validate(); err == nil {
		t.Fatal("realtime without event delivery and notification client accepted")
	}
	cfg.EventDeliveryEnabled = true
	if cfg.Clients == nil {
		cfg.Clients = map[string]ClientConfig{}
	}
	cfg.Clients["notification-service"] = ClientConfig{BaseURL: "http://localhost:8106", Secret: []byte("s")}
	if err := cfg.Validate(); err != nil && contains(err.Error(), "FLEET_REALTIME_AUDIENCES_ENABLED") {
		t.Fatalf("configured realtime refused: %v", err)
	}
}

func contains(s, sub string) bool {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}
