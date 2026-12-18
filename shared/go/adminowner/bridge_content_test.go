package adminowner

import "testing"

func TestMatchBridgeContentNeedsOneRecord(t *testing.T) {
	if _, d, ref, ok := MatchBridgeContent("verification/resources/provider-case-documents/doc-1/content"); !ok || ref != "doc-1" || d.Kind != "provider-case-documents" {
		t.Fatalf("document content not matched: %v %q %q", ok, ref, d.Kind)
	}
	for _, path := range []string{
		"verification/resources/provider-case-documents/content",
		"verification/resources/provider-case-documents/doc-1",
		"verification/resources/unknown-kind/doc-1/content",
		"verification/resources/provider-case-documents/doc-1/content/extra",
	} {
		if _, _, _, ok := MatchBridgeContent(path); ok {
			t.Fatalf("matched %q", path)
		}
	}
}
