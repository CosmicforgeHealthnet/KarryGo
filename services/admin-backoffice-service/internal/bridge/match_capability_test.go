package bridge

import (
	"net/http"
	"testing"
)

func TestRecordContentIsAuthorizedAsTheRecordRead(t *testing.T) {
	record, ok := matchCapability(http.MethodGet, "/verification/resources/vendor-cases/case-1")
	if !ok {
		t.Fatal("record read must match")
	}
	for _, path := range []string{
		"/verification/resources/vendor-cases/case-1:applicant/content",
		"/verification/resources/vendor-cases/case-1:2/content",
	} {
		got, ok := matchCapability(http.MethodGet, path)
		if !ok || got.ID != record.ID {
			t.Fatalf("%s = %q %v, want the record read %q", path, got.ID, ok, record.ID)
		}
	}
	if _, ok := matchCapability(http.MethodPost, "/verification/resources/vendor-cases/case-1/content"); ok {
		t.Fatal("content is read-only")
	}
	if _, ok := matchCapability(http.MethodGet, "/verification/resources/unknown-kind/case-1/content"); ok {
		t.Fatal("content of an unregistered kind must not match")
	}
	// A capability that is itself a content route keeps its own identity.
	media, ok := matchCapability(http.MethodPost, "/media/case-grants/grant-1/content")
	if ok && media.ID == record.ID {
		t.Fatal("media evidence must not resolve to a record read")
	}
}
