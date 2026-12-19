package commcontract

import "testing"

func TestCleanPhotoURL(t *testing.T) {
	ok := map[string]string{
		"":                               "",
		"  https://cdn.example/a.jpg ":   "https://cdn.example/a.jpg",
		"/api/v1/commerce/media/ref_123": "/api/v1/commerce/media/ref_123",
	}
	for in, want := range ok {
		got, err := CleanPhotoURL(in)
		if err != nil || got != want {
			t.Fatalf("CleanPhotoURL(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	for _, bad := range []string{"http://x/a.jpg", "javascript:alert(1)", "/etc/passwd", "https://x/a b.jpg", "local-private://p/a.jpg"} {
		if _, err := CleanPhotoURL(bad); err == nil {
			t.Fatalf("CleanPhotoURL(%q) accepted", bad)
		}
	}
}
