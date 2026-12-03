package section29contract

import "testing"

// TestSection65OpenAPIProbesAndDependencyStatus pins the Section 65.1 routes
// in the reliability spec: the three probes are unauthenticated (an
// orchestrator holds no token) and the dependency status route is internal
// service-authenticated only.
func TestSection65OpenAPIProbesAndDependencyStatus(t *testing.T) {
	spec := loadSpec(t)
	paths := spec["paths"].(map[string]any)
	for _, path := range []string{"/healthz", "/readyz", "/version"} {
		item, ok := paths[path].(map[string]any)
		if !ok {
			t.Fatalf("spec is missing %s", path)
		}
		security, ok := item["get"].(map[string]any)["security"].([]any)
		if !ok || len(security) != 0 {
			t.Errorf("%s must declare an empty security requirement", path)
		}
	}
	item, ok := paths["/internal/fleet-partner/v1/status/dependencies"].(map[string]any)
	if !ok {
		t.Fatal("spec is missing the dependency status route")
	}
	security, _ := item["get"].(map[string]any)["security"].([]any)
	if len(security) != 1 {
		t.Fatalf("dependency status must require internal service auth, got %v", security)
	}
	if _, ok := security[0].(map[string]any)["internalServiceAuth"]; !ok {
		t.Fatalf("dependency status security = %v", security)
	}
	readyz := paths["/readyz"].(map[string]any)["get"].(map[string]any)["responses"].(map[string]any)
	if _, ok := readyz["503"]; !ok {
		t.Fatal("/readyz must document the 503 not_ready response")
	}
}
