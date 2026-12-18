package mediaclient

import "testing"

func TestAssetIDReadsStoredAddresses(t *testing.T) {
	const id = "a027114f-8f4f-4bfe-9f79-f547d212f4f5"
	for _, address := range []string{"/files/" + id + "/content", "/" + id + "/download", "https://media.example/api/v1/media-files/files/" + id + "/content"} {
		if got, ok := AssetID(address); !ok || got != id {
			t.Fatalf("AssetID(%q) = %q, %v", address, got, ok)
		}
	}
	for _, address := range []string{"", "/files/not-an-id/content", "/files/" + id, "https://evil.example/?u=/files/" + id + "/content"} {
		if got, ok := AssetID(address); ok {
			t.Fatalf("AssetID(%q) accepted %q", address, got)
		}
	}
}
