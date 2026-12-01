package http

import (
	"encoding/json"
	"os"
	"strings"
	"testing"
)

// The mounted routes and docs/openapi/fleet-driver-chat.openapi.json agree.
func TestDriverChatRoutesMatchTheirDocument(t *testing.T) {
	raw, err := os.ReadFile("../../../../docs/openapi/fleet-driver-chat.openapi.json")
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Paths map[string]map[string]struct {
			OperationID string `json:"operationId"`
			Permission  string `json:"x-permission"`
		} `json:"paths"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	documented := 0
	for _, ops := range doc.Paths {
		documented += len(ops)
	}
	routes := (&Handler{}).TenantRoutes()
	if documented != len(routes) {
		t.Fatalf("%d documented operations, %d routes", documented, len(routes))
	}
	for _, r := range routes {
		path := "/fleet-partner/v1" + r.Path
		for _, part := range strings.Split(r.Path, "/") {
			if strings.HasPrefix(part, ":") {
				path = strings.Replace(path, part, "{"+part[1:]+"}", 1)
			}
		}
		op, ok := doc.Paths[path][strings.ToLower(r.Method)]
		if !ok || op.OperationID != r.OperationID || op.Permission != r.Permission || r.Permission != PermissionUse {
			t.Errorf("%s %s: documented as %+v", r.Method, path, op)
		}
	}
}

func TestNoClientMountsNothing(t *testing.T) {
	var h *Handler
	h.RegisterTenantRoutes(nil) // must not panic
	NewHandler(nil, nil, nil).RegisterTenantRoutes(nil)
}
