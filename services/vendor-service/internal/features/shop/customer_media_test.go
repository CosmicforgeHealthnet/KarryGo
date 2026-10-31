package shop

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestCustomerDiscoveryMediaProjection(t *testing.T) {
	item := DiscoveryItem{ProductRef: "p-1", MediaRefs: []string{"front-photo", "detail-photo"}}
	view := CustomerViewOf(item)
	if len(view.MediaRefs) != 2 || view.MediaRefs[0] != "front-photo" || view.MediaRefs[1] != "detail-photo" {
		t.Fatal("product media order was lost")
	}
	data, err := json.Marshal(view)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(data), `"media_refs":["front-photo","detail-photo"]`) {
		t.Fatal(string(data))
	}
	if strings.Contains(string(data), "physical_on_hand") {
		t.Fatal("internal inventory leaked")
	}
	data, err = json.Marshal(CustomerViewOf(DiscoveryItem{}))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(data), `"media_refs":[]`) {
		t.Fatal("missing media must be an empty array")
	}
}
