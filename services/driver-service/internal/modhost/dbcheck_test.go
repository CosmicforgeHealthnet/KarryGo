package modhost

import (
	"strings"
	"testing"
)

const shared = "postgres://u:p@localhost:5452/driver_service?sslmode=disable"

func withPath(dsn, path string) string {
	return dsn + "&options=-c%20search_path%3D" + strings.ReplaceAll(path, ",", "%2C")
}

func TestCheckSharedDatabases_OwnSchemasAccepted(t *testing.T) {
	err := CheckSharedDatabases(map[string]string{
		"taxi":     withPath(shared, "taxi,public"),
		"dispatch": withPath(shared, "dispatch,public"),
		"hauling":  shared + "&search_path=hauling,public",
	})
	if err != nil {
		t.Fatalf("own schemas refused: %v", err)
	}
}

func TestCheckSharedDatabases_SeparateDatabasesAccepted(t *testing.T) {
	err := CheckSharedDatabases(map[string]string{
		"taxi":     "postgres://u:p@localhost:5434/taxi_service?sslmode=disable",
		"dispatch": "postgres://u:p@localhost:5435/dispatch_delivery_service?sslmode=disable",
		"hauling":  "",
	})
	if err != nil {
		t.Fatalf("separate databases refused: %v", err)
	}
}

func TestCheckSharedDatabases_NoSchemaRefused(t *testing.T) {
	err := CheckSharedDatabases(map[string]string{
		"taxi":    shared,
		"hauling": shared,
	})
	if err == nil || !strings.Contains(err.Error(), "hauling and taxi") || !strings.Contains(err.Error(), `"public"`) {
		t.Fatalf("expected a clash in public, got %v", err)
	}
}

func TestCheckSharedDatabases_SameSchemaRefused(t *testing.T) {
	err := CheckSharedDatabases(map[string]string{
		"taxi":     withPath(shared, "taxi,public"),
		"dispatch": withPath(shared, "taxi,public"),
		"hauling":  withPath(shared, "hauling,public"),
	})
	if err == nil || !strings.Contains(err.Error(), "dispatch and taxi") {
		t.Fatalf("expected dispatch/taxi clash, got %v", err)
	}
	if strings.Contains(err.Error(), "hauling") {
		t.Fatalf("hauling has its own schema and must not be named: %v", err)
	}
}

func TestCheckSharedDatabases_DifferentHostsDoNotClash(t *testing.T) {
	err := CheckSharedDatabases(map[string]string{
		"taxi":     "postgres://u:p@db-a:5432/driver_service",
		"dispatch": "postgres://u:p@db-b:5432/driver_service",
	})
	if err != nil {
		t.Fatalf("different hosts refused: %v", err)
	}
}

func TestCheckSharedDatabases_UnreadableSetting(t *testing.T) {
	if err := CheckSharedDatabases(map[string]string{"taxi": "postgres://u:p@localhost:notaport/x"}); err == nil {
		t.Fatal("expected an error for an unreadable setting")
	}
}

func TestFirstSchema(t *testing.T) {
	cases := []struct {
		name   string
		params map[string]string
		want   string
	}{
		{"none", map[string]string{}, "public"},
		{"direct", map[string]string{"search_path": "taxi, public"}, "taxi"},
		{"user first", map[string]string{"search_path": `"$user", hauling`}, "hauling"},
		{"options", map[string]string{"options": "-c search_path=dispatch,public"}, "dispatch"},
		{"options joined", map[string]string{"options": "-csearch_path=dispatch"}, "dispatch"},
		{"options long form", map[string]string{"options": "--search-path=taxi"}, "taxi"},
		{"options last wins", map[string]string{"options": "-c search_path=a -c statement_timeout=5s -c search_path=b"}, "b"},
		{"direct beats options", map[string]string{"search_path": "taxi", "options": "-c search_path=b"}, "taxi"},
		{"quoted", map[string]string{"search_path": `"Taxi",public`}, "Taxi"},
	}
	for _, tc := range cases {
		if got := FirstSchema(tc.params); got != tc.want {
			t.Errorf("%s: got %q want %q", tc.name, got, tc.want)
		}
	}
}
