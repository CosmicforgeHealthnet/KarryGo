package masterreleasecontract

// Spec 71.3.1: "Every enabled route appears in OpenAPI with request/response/
// error examples and permission."
//
// The route set is internal/platform/riskregistry. section28contract's
// TestRouteRiskRegistry_CoversEveryMountedRoute already fails when a mounted
// route (enumerated from the live manifests in internal/routecatalogue) has no
// registry entry, so "every registry route is documented" means every mounted
// route is documented.
//
// Documents are read from both OpenAPI locations (the service's
// docs/openapi and the repository's docs/openapi). The three documents
// written by docs/openapi/generate_core.go are checked operation by operation;
// the per-section documents written earlier are checked for coverage only,
// because none of them carries error examples and this stream may not change
// their content (their routes get permission and error examples through the
// generated route catalogue, which names them as the detailed contract).

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/riskregistry"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
	"cosmicforge/logistics/services/fleet-partner-service/internal/routecatalogue"
)

const (
	coreTenantDoc   = "fleet-core-tenant.openapi.json"
	coreInternalDoc = "fleet-core-internal.openapi.json"
	routeCatalogue  = "fleet-route-catalogue.openapi.json"
)

var generatedDocs = map[string]bool{coreTenantDoc: true, coreInternalDoc: true, routeCatalogue: true}

// publicRouteClasses are the route classes allowed to carry no organization
// permission. They still carry an x-permission sentinel naming what gates
// them; the check below only waives the requirement for them.
var publicRouteClasses = map[string]bool{"public_health": true, "public_pre_session": true}

var openAPIParam = regexp.MustCompile(`\{[^}]+\}|:[A-Za-z0-9_]+`)

type documentedOperation struct {
	document, method, path string
	op                     map[string]any
	doc                    map[string]any
}

type openAPIIndex struct {
	byRoute map[string][]documentedOperation
	byDoc   map[string][]documentedOperation
}

func routeKey(method, path string) string {
	return strings.ToUpper(method) + " " + openAPIParam.ReplaceAllString(path, "{}")
}

// loadOpenAPIDocuments reads every OpenAPI document in both locations. A
// document's paths are joined to its server URL when that URL is a Fleet
// route prefix; the Section 17/18 documents' legacy "/api/v1/corporate/fleet"
// server stands for the corporate prefix.
func loadOpenAPIDocuments(t *testing.T) openAPIIndex {
	t.Helper()
	index := openAPIIndex{byRoute: map[string][]documentedOperation{}, byDoc: map[string][]documentedOperation{}}
	for _, dir := range []string{"docs/openapi", "../../docs/openapi"} {
		files, err := filepath.Glob(filepath.Join(moduleRoot, dir, "*.json"))
		if err != nil {
			t.Fatal(err)
		}
		if len(files) == 0 {
			t.Fatalf("no OpenAPI documents found in %s", dir)
		}
		for _, file := range files {
			raw, err := os.ReadFile(file)
			if err != nil {
				t.Fatal(err)
			}
			var doc map[string]any
			if err = json.Unmarshal(raw, &doc); err != nil {
				t.Fatalf("%s: %v", file, err)
			}
			if _, ok := doc["openapi"]; !ok {
				continue
			}
			name := dir + "/" + filepath.Base(file)
			prefix := ""
			servers, _ := doc["servers"].([]any)
			for _, raw := range servers {
				url, _ := raw.(map[string]any)["url"].(string)
				switch {
				case strings.HasPrefix(url, "/internal/") || strings.HasPrefix(url, "/fleet-partner/"):
					prefix = url
				case strings.HasPrefix(url, "/api/"):
					prefix = routecatalogue.TenantPrefix
				}
			}
			paths, _ := doc["paths"].(map[string]any)
			for path, rawItem := range paths {
				item, _ := rawItem.(map[string]any)
				full := path
				if prefix != "" && !strings.HasPrefix(path, "/fleet-partner") && !strings.HasPrefix(path, "/internal") {
					full = prefix + path
				}
				for method, rawOp := range item {
					switch method {
					case "get", "post", "put", "patch", "delete":
					default:
						continue
					}
					op, _ := rawOp.(map[string]any)
					entry := documentedOperation{document: name, method: strings.ToUpper(method), path: full, op: op, doc: doc}
					index.byRoute[routeKey(method, full)] = append(index.byRoute[routeKey(method, full)], entry)
					index.byDoc[filepath.Base(file)] = append(index.byDoc[filepath.Base(file)], entry)
				}
			}
		}
	}
	return index
}

func resolveRef(doc map[string]any, value any) map[string]any {
	node, _ := value.(map[string]any)
	for depth := 0; node != nil && depth < 8; depth++ {
		ref, ok := node["$ref"].(string)
		if !ok {
			return node
		}
		var cursor any = doc
		for _, part := range strings.Split(strings.TrimPrefix(ref, "#/"), "/") {
			m, _ := cursor.(map[string]any)
			cursor = m[part]
		}
		node, _ = cursor.(map[string]any)
	}
	return node
}

// errorExampleCodes returns, per 4xx/5xx status, the error codes the
// operation gives examples for.
func errorExampleCodes(entry documentedOperation) map[string][]string {
	out := map[string][]string{}
	responses, _ := entry.op["responses"].(map[string]any)
	for status, raw := range responses {
		if status == "" || (status[0] != '4' && status[0] != '5') {
			continue
		}
		response := resolveRef(entry.doc, raw)
		content, _ := response["content"].(map[string]any)
		for _, rawMedia := range content {
			media, _ := rawMedia.(map[string]any)
			if examples, ok := media["examples"].(map[string]any); ok {
				for _, rawExample := range examples {
					example := resolveRef(entry.doc, rawExample)
					value, _ := example["value"].(map[string]any)
					body, _ := value["error"].(map[string]any)
					if code, _ := body["code"].(string); code != "" {
						out[status] = append(out[status], code)
					}
				}
			}
			if example, ok := media["example"].(map[string]any); ok {
				body, _ := example["error"].(map[string]any)
				if code, _ := body["code"].(string); code != "" {
					out[status] = append(out[status], code)
				}
			}
		}
	}
	return out
}

func hasCode(codes map[string][]string, status, code string) bool {
	for _, c := range codes[status] {
		if c == code {
			return true
		}
	}
	return false
}

// servedPaths maps each riskregistry key to the path(s) clients call for it.
// Usually that is the key itself; CRM's customer-token routes are keyed under
// the corporate prefix but served under /fleet-partner/public/v1, and two of
// them share their key with the staff route of the same name.
func servedPaths() map[string][]string {
	keyed := map[string]bool{}
	out := map[string][]string{}
	for _, r := range routecatalogue.Manifested() {
		key := r.Method + " " + r.Path
		if r.Mounted != "" {
			out[key] = append(out[key], r.Mounted)
		} else {
			keyed[key] = true
		}
	}
	for _, list := range [][]routecatalogue.Registered{routecatalogue.Manifestless(), routecatalogue.StaticPlatform(), routecatalogue.PendingObjectDeclaration()} {
		for _, r := range list {
			keyed[r.Method+" "+r.Path] = true
		}
	}
	for _, entry := range riskregistry.All() {
		key := entry.Method + " " + entry.Path
		if keyed[key] || len(out[key]) == 0 {
			out[key] = append(out[key], entry.Path)
		}
	}
	return out
}

// TestOpenAPIDocumentsCoverEveryRegisteredRoute fails when a route has no
// detailed contract in any document, or no catalogue entry carrying its
// permission and at least one error example.
func TestOpenAPIDocumentsCoverEveryRegisteredRoute(t *testing.T) {
	index := loadOpenAPIDocuments(t)
	var missingDetailed, missingCatalogue, noPermission, noErrorExample []string
	served := servedPaths()
	for _, entry := range riskregistry.All() {
		for _, path := range served[entry.Method+" "+entry.Path] {
			key := entry.Method + " " + path
			var detailed bool
			var catalogue *documentedOperation
			ops := index.byRoute[routeKey(entry.Method, path)]
			for i := range ops {
				if filepath.Base(ops[i].document) == routeCatalogue {
					catalogue = &ops[i]
				} else {
					detailed = true
				}
			}
			if !detailed {
				missingDetailed = append(missingDetailed, key)
			}
			if catalogue == nil {
				missingCatalogue = append(missingCatalogue, key)
				continue
			}
			permission, _ := catalogue.op["x-permission"].(string)
			class, _ := catalogue.op["x-auth-class"].(string)
			if strings.TrimSpace(permission) == "" && !publicRouteClasses[class] {
				noPermission = append(noPermission, key)
			}
			if len(errorExampleCodes(*catalogue)) == 0 {
				noErrorExample = append(noErrorExample, key)
			}
		}
	}
	report := func(label string, keys []string) {
		if len(keys) > 0 {
			sort.Strings(keys)
			t.Errorf("%d route(s) %s (run go run ./docs/openapi/generate_core.go):\n  %s", len(keys), label, strings.Join(keys, "\n  "))
		}
	}
	report("appear in no OpenAPI document other than the route catalogue", missingDetailed)
	report("are missing from "+routeCatalogue, missingCatalogue)
	report("have no x-permission in the route catalogue", noPermission)
	report("have no error example in the route catalogue", noErrorExample)
}

// TestGeneratedOpenAPIOperationsAreComplete checks every operation in the
// generated documents: permission, route class, Section 63 error examples
// appropriate to the route, and agreement with the live registries the
// generator read (so a stale document fails rather than misleads).
func TestGeneratedOpenAPIOperationsAreComplete(t *testing.T) {
	index := loadOpenAPIDocuments(t)
	registry := map[string]string{}    // served route -> risk class
	registryKey := map[string]string{} // served route -> riskregistry key path
	served := servedPaths()
	for _, entry := range riskregistry.All() {
		for _, path := range served[entry.Method+" "+entry.Path] {
			registry[entry.Method+" "+path] = entry.RiskClass
			registryKey[entry.Method+" "+path] = entry.Path
		}
	}
	manifestPermission := map[string]string{}
	for _, r := range routecatalogue.Manifested() {
		manifestPermission[r.Method+" "+r.Path] = r.Permission
	}
	ginPath := regexp.MustCompile(`\{([^}]+)\}`)
	for name := range generatedDocs {
		ops := index.byDoc[name]
		if len(ops) == 0 {
			t.Fatalf("%s has no operations", name)
		}
		seenIDs := map[string]string{}
		for _, entry := range ops {
			template := ginPath.ReplaceAllString(entry.path, ":$1")
			key := entry.method + " " + template
			owner := name + " " + key
			id, _ := entry.op["operationId"].(string)
			if id == "" {
				t.Errorf("%s has no operationId", owner)
			} else if prior, dup := seenIDs[id]; dup {
				t.Errorf("%s reuses operationId %s of %s", owner, id, prior)
			}
			seenIDs[id] = key
			risk, registered := registry[key]
			if !registered {
				t.Errorf("%s documents a route that is not in riskregistry (stale document)", owner)
				continue
			}
			if got, _ := entry.op["x-risk-class"].(string); got != risk {
				t.Errorf("%s x-risk-class = %q, riskregistry says %q", owner, got, risk)
			}
			permission, _ := entry.op["x-permission"].(string)
			class, _ := entry.op["x-auth-class"].(string)
			if class == "" {
				t.Errorf("%s has no x-auth-class", owner)
			}
			if strings.TrimSpace(permission) == "" && !publicRouteClasses[class] {
				t.Errorf("%s has no x-permission", owner)
			}
			if want, ok := manifestPermission[key]; ok && want != "" && permission != want {
				t.Errorf("%s x-permission = %q, the live manifest says %q", owner, permission, want)
			}
			if !strings.Contains(entry.op["description"].(string), permission) {
				t.Errorf("%s description does not state the permission", owner)
			}
			action, stepUp := stepup.RouteActionClass(entry.method, registryKey[key])
			if got, _ := entry.op["x-step-up-action-class"].(string); got != action {
				t.Errorf("%s x-step-up-action-class = %q, stepup registry says %q", owner, got, action)
			}

			codes := errorExampleCodes(entry)
			if len(codes) == 0 {
				t.Errorf("%s has no error example", owner)
				continue
			}
			if class != "public_health" && class != "metrics_token" {
				want := []string{"401", "403", "404", "422", "429"}
				if entry.method != "GET" {
					want = append(want, "409")
				}
				for _, status := range want {
					if len(codes[status]) == 0 {
						t.Errorf("%s has no %s error example", owner, status)
					}
				}
			}
			if stepUp && !hasCode(codes, "401", "mfa_required") {
				t.Errorf("%s needs step-up but has no 401 mfa_required example", owner)
			}
			if required, _ := entry.op["x-idempotency-required"].(bool); required && !hasCode(codes, "400", "idempotency_key_required") {
				t.Errorf("%s requires Idempotency-Key but has no 400 idempotency_key_required example", owner)
			}
			if mode, _ := entry.op["x-if-match"].(string); mode != "" && mode != "none" && !hasCode(codes, "409", "version_conflict") {
				t.Errorf("%s takes If-Match but has no 409 version_conflict example", owner)
			}

			responses, _ := entry.op["responses"].(map[string]any)
			success := false
			for status, raw := range responses {
				if strings.HasPrefix(status, "2") {
					media, _ := resolveRef(entry.doc, raw)["content"].(map[string]any)["application/json"].(map[string]any)
					if _, ok := media["example"]; ok {
						success = true
					}
				}
			}
			if !success {
				t.Errorf("%s has no success response example", owner)
			}
			if body, ok := entry.op["requestBody"].(map[string]any); ok {
				media, _ := body["content"].(map[string]any)["application/json"].(map[string]any)
				if _, ok := media["example"]; !ok {
					t.Errorf("%s has a request body without an example", owner)
				}
			} else if entry.method == "POST" || entry.method == "PUT" || entry.method == "PATCH" {
				t.Errorf("%s is a command without a request body", owner)
			}
		}
	}
}

// TestRouteCatalogueNamesRealDetailedContracts proves each catalogue entry's
// x-detailed-contract names a document that exists and describes the route.
func TestRouteCatalogueNamesRealDetailedContracts(t *testing.T) {
	index := loadOpenAPIDocuments(t)
	for _, entry := range index.byDoc[routeCatalogue] {
		contracts, _ := entry.op["x-detailed-contract"].([]any)
		if len(contracts) == 0 {
			t.Errorf("%s %s names no detailed contract", entry.method, entry.path)
			continue
		}
		for _, raw := range contracts {
			name, _ := raw.(string)
			found := false
			for _, other := range index.byRoute[routeKey(entry.method, entry.path)] {
				if other.document == name {
					found = true
				}
			}
			if !found {
				t.Errorf("%s %s names %q, which does not describe it", entry.method, entry.path, name)
			}
		}
	}
}
