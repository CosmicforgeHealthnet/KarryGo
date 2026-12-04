package idempotency

import "testing"

func TestResourceOf(t *testing.T) {
	typ, id := ResourceOf("POST /fleet-partner/v1/exports", []byte(`{"data":{"id":"exp_1"}}`))
	if typ != "exports" || id != "exp_1" {
		t.Fatalf("got %q %q", typ, id)
	}
	typ, id = ResourceOf("POST /fleet-partner/v1/privacy-requests/:requestId/decisions", []byte(`not json`))
	if typ != "privacy-requests" || id != "" {
		t.Fatalf("got %q %q", typ, id)
	}
}
