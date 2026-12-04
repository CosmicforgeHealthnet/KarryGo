package redact

import (
	"strings"
	"testing"
)

// Section 66 SEC-004: free text headed for a log line or an error column is
// stripped of tokens, one-time codes, credentials and full identifiers.
func TestSection66_SEC004_TextScrubsTokensOTPsAndFullIDs(t *testing.T) {
	in := `POST https://svc:hunter2@wallet.internal/x failed: Authorization: Bearer abc.def.ghi ` +
		`jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c3IifQ.c2lnbmF0dXJl token=tok_live_123 otp=482913 ` +
		`body={"otp":"771204","refreshToken":"rt_secret_9"} code: 559102 password="p w" api_key=k_9 nin 12345678901 account 0123456789 phone 2348012345678`
	out := Text(in)
	for _, secret := range []string{"hunter2", "abc.def.ghi", "eyJhbGciOiJIUzI1NiJ9", "tok_live_123", "482913",
		"559102", "771204", "rt_secret_9", "p w", "k_9", "12345678901", "0123456789", "2348012345678"} {
		if strings.Contains(out, secret) {
			t.Fatalf("scrubbed text leaks %q: %s", secret, out)
		}
	}
	// Enough context survives to debug: the host, the operation and the last
	// four digits of an identifier.
	for _, keep := range []string{"wallet.internal/x failed", "***8901"} {
		if !strings.Contains(out, keep) {
			t.Fatalf("scrubbed text lost %q: %s", keep, out)
		}
	}
	if got := Text(strings.Repeat("x", 1000)); len(got) != MaxTextLength {
		t.Fatalf("length bound = %d", len(got))
	}
	if Text("") != "" {
		t.Fatal("empty text must stay empty")
	}
}
