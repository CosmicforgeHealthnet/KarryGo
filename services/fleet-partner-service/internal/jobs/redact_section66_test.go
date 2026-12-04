package jobs

import (
	"strings"
	"testing"
)

func TestSection66RedactMessageScrubsCredentials(t *testing.T) {
	in := `dial postgres://fleet:hunter2@db/x failed; token=abc123 Authorization: Bearer eyJ.x.y password: "p w" api_key=k1`
	out := redactMessage(in)
	for _, secret := range []string{"hunter2", "abc123", "eyJ.x.y", "p w", "k1"} {
		if strings.Contains(out, secret) {
			t.Fatalf("redacted message leaks %q: %s", secret, out)
		}
	}
	if !strings.Contains(out, "dial postgres://[REDACTED]@db/x failed") {
		t.Fatalf("safe context lost: %s", out)
	}
	if got := redactMessage(strings.Repeat("a", 400)); len(got) != 300 {
		t.Fatalf("length bound = %d", len(got))
	}
}
