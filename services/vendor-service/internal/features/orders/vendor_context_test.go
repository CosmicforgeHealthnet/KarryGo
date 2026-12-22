package orders

import (
	"encoding/json"
	"testing"
)

func TestFirstName(t *testing.T) {
	cases := map[string]string{
		"Adaeze Okafor": "Adaeze",
		"  Tunde  ":     "Tunde",
		"":              "",
		"Mary Jane Ade": "Mary",
	}
	for in, want := range cases {
		if got := firstName(in); got != want {
			t.Fatalf("firstName(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestDeliveryAreaIsShortAndNotTheStreet(t *testing.T) {
	cases := []struct {
		address string
		want    string
	}{
		{"12 Ibb Way, Lokoja, Kogi, Nigeria", "Lokoja"},
		{"RJ8V+53V, Zongon Daji 264103, Kogi", "Zongon Daji 264103"},
		{"Yaba", "Yaba"},
		{"A very long single line address that goes on and on forever", ""},
		{"", ""},
	}
	for _, c := range cases {
		if got := deliveryArea(AddressSnapshot{Address: c.address}); got != c.want {
			t.Fatalf("deliveryArea(%q) = %q, want %q", c.address, got, c.want)
		}
	}
}

func TestHasOptions(t *testing.T) {
	if hasOptions(json.RawMessage(`[]`)) || hasOptions(json.RawMessage(`null`)) || hasOptions(nil) {
		t.Fatal("empty options must not be attached")
	}
	if !hasOptions(json.RawMessage(`[{"group_name":"Size","option_name":"Large"}]`)) {
		t.Fatal("a chosen option must be attached")
	}
}

func TestAttachVendorContextWithoutDatabaseIsANoop(t *testing.T) {
	orders := []VendorOrder{{ID: "v1", ParentOrderID: "p1"}}
	(&Service{}).attachVendorContext(t.Context(), orders)
	if orders[0].CustomerFirstName != "" || orders[0].DeliveryArea != "" {
		t.Fatal("no store means no extra fields")
	}
}

func TestRiderPhotoPathKeepsOnlyDispatchLinks(t *testing.T) {
	good := "/api/v1/dispatch/chat-photos/abc?e=1&s=2"
	if riderPhotoPath(good) != good {
		t.Fatal("a Dispatch signed link must pass")
	}
	for _, bad := range []string{"https://evil.example/x.png", "/api/v1/other", "", "/api/v1/dispatch/chat-photos/a b"} {
		if riderPhotoPath(bad) != "" {
			t.Fatalf("%q must be dropped", bad)
		}
	}
}
