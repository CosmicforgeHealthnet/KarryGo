package masterreleasecontract

import (
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
)

// section66IDs is the complete Section 66 acceptance matrix (103 IDs) in
// specification order.
var section66IDs = []string{
	"TEN-001", "TEN-002", "TEN-003",
	"IAM-001", "IAM-002", "IAM-003", "IAM-004", "IAM-005", "IAM-006", "IAM-007",
	"PROV-001", "PROV-002", "PROV-003", "PROV-004", "PROV-005", "PROV-006", "PROV-007", "PROV-008", "PROV-009",
	"ASN-001", "ASN-002", "ASN-003", "ASN-004", "ASN-005", "ASN-006", "ASN-007", "ASN-008", "ASN-009", "ASN-010", "ASN-011", "ASN-012", "ASN-013",
	"TRIP-001", "TRIP-002", "TRIP-003", "TRIP-004",
	"PRICE-001", "PRICE-002",
	"WAL-001", "WAL-002", "WAL-003", "WAL-004", "WAL-005", "WAL-006", "WAL-007",
	"ORD-001", "ORD-002", "ORD-003", "ORD-004",
	"SHIP-001", "SHIP-002", "SHIP-003",
	"ROUTE-001", "ROUTE-002", "ROUTE-003",
	"ASSET-001", "ASSET-002", "ASSET-003", "ASSET-004",
	"MNT-001", "MNT-002", "FUEL-001",
	"COMP-001", "COMP-002",
	"SAFE-001", "SAFE-002",
	"PROOF-001", "PROOF-002",
	"WH-001", "WH-002", "WH-003", "WH-004",
	"FIN-001", "FIN-002", "FIN-003", "FIN-004",
	"EVT-001", "EVT-002", "EVT-003", "EVT-004",
	"JOB-001", "JOB-002", "JOB-003",
	"SEC-001", "SEC-002", "SEC-003", "SEC-004", "SEC-005", "SEC-006",
	"EXP-001", "IMP-001", "IMP-002",
	"BC-001", "BC-002", "BC-003",
	"MIG-001", "MIG-002", "MIG-003", "MIG-004",
	"PERF-001", "PERF-002",
	"DR-001", "DR-002",
}

// section66PendingOtherStream lists the IDs whose tests are written by work
// stream X1 in parallel; the coordinator fills their tests at merge and then
// empties this set.
var section66PendingOtherStream = map[string]bool{
	"WH-001": true, "WH-002": true, "WH-003": true, "MNT-002": true, "ASSET-001": true,
}

type section66Test struct {
	Package string `json:"package"`
	Name    string `json:"name"`
}

type section66Entry struct {
	ID             string          `json:"id"`
	Scenario       string          `json:"scenario"`
	RequiredResult string          `json:"requiredResult"`
	Tests          []section66Test `json:"tests"`
	Status         string          `json:"status"`
	Note           string          `json:"note"`
}

// section66InfrastructureBound may be NOT_APPLICABLE_IN_CODE: they need
// infrastructure or another repository's suite (ADR-021).
var section66InfrastructureBound = map[string]bool{
	"DR-001": true, "PERF-001": true, "PERF-002": true, "MIG-002": true, "BC-002": true,
}

var section66DocReference = regexp.MustCompile(`docs/(adr|runbooks)/[A-Za-z0-9._-]+\.md`)

// testFunctionsIn returns the top-level Test functions declared in the
// _test.go files of one package directory.
func testFunctionsIn(t *testing.T, cache map[string]map[string]bool, pkg string) map[string]bool {
	t.Helper()
	if found, ok := cache[pkg]; ok {
		return found
	}
	found := map[string]bool{}
	dir := filepath.Join(moduleRoot, filepath.FromSlash(pkg))
	files, err := filepath.Glob(filepath.Join(dir, "*_test.go"))
	if err != nil {
		t.Fatalf("glob %s: %v", dir, err)
	}
	fset := token.NewFileSet()
	for _, file := range files {
		parsed, err := parser.ParseFile(fset, file, nil, parser.SkipObjectResolution)
		if err != nil {
			t.Fatalf("parse %s: %v", file, err)
		}
		for _, decl := range parsed.Decls {
			fn, ok := decl.(*ast.FuncDecl)
			if ok && fn.Recv == nil && strings.HasPrefix(fn.Name.Name, "Test") {
				found[fn.Name.Name] = true
			}
		}
	}
	cache[pkg] = found
	return found
}

func TestSection66TraceabilityCoversEveryIDWithExistingTests(t *testing.T) {
	var entries []section66Entry
	decodeJSON(t, "docs/section66-test-traceability.json", &entries)
	if len(entries) != len(section66IDs) {
		t.Fatalf("traceability has %d entries, want %d", len(entries), len(section66IDs))
	}
	cache := map[string]map[string]bool{}
	for index, entry := range entries {
		if entry.ID != section66IDs[index] {
			t.Fatalf("entry %d is %q, want %q (specification order)", index, entry.ID, section66IDs[index])
		}
		if strings.TrimSpace(entry.Scenario) == "" || strings.TrimSpace(entry.RequiredResult) == "" || strings.TrimSpace(entry.Note) == "" {
			t.Errorf("%s lacks scenario, required result or note", entry.ID)
		}
		switch entry.Status {
		case "COVERED":
		case "NOT_APPLICABLE_IN_CODE":
			if !section66InfrastructureBound[entry.ID] {
				t.Errorf("%s is NOT_APPLICABLE_IN_CODE but is not infrastructure-bound", entry.ID)
			}
			refs := section66DocReference.FindAllString(entry.Note, -1)
			if len(refs) == 0 {
				t.Errorf("%s is NOT_APPLICABLE_IN_CODE without an ADR or runbook reference", entry.ID)
			}
			for _, ref := range refs {
				if _, err := os.Stat(filepath.Join(moduleRoot, filepath.FromSlash(ref))); err != nil {
					t.Errorf("%s references missing document %s", entry.ID, ref)
				}
			}
		default:
			t.Errorf("%s has unsupported status %q", entry.ID, entry.Status)
		}
		if len(entry.Tests) == 0 {
			if entry.Status == "COVERED" && !section66PendingOtherStream[entry.ID] {
				t.Errorf("%s is COVERED without tests", entry.ID)
			}
			continue
		}
		for _, test := range entry.Tests {
			if !testFunctionsIn(t, cache, test.Package)[test.Name] {
				t.Errorf("%s cites %s.%s, which does not exist", entry.ID, test.Package, test.Name)
			}
		}
	}
}

// Every test named after a Section 66 ID must be cited for that ID, so the
// traceability file cannot silently fall behind the tests.
func TestSection66NamedTestsAreTraced(t *testing.T) {
	var entries []section66Entry
	decodeJSON(t, "docs/section66-test-traceability.json", &entries)
	cited := map[string]map[string]bool{}
	for _, entry := range entries {
		key := strings.ReplaceAll(entry.ID, "-", "")
		for _, test := range entry.Tests {
			if cited[key] == nil {
				cited[key] = map[string]bool{}
			}
			cited[key][test.Package+"."+test.Name] = true
		}
	}
	named := regexp.MustCompile(`^TestSection66_([A-Z]+[0-9]{3})_`)
	var missing []string
	err := filepath.WalkDir(filepath.Join(moduleRoot, "internal"), func(path string, entry os.DirEntry, err error) error {
		if err != nil || entry.IsDir() || !strings.HasSuffix(path, "_test.go") {
			return err
		}
		parsed, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.SkipObjectResolution)
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(moduleRoot, filepath.Dir(path))
		if err != nil {
			return err
		}
		pkg := filepath.ToSlash(rel)
		for _, decl := range parsed.Decls {
			fn, ok := decl.(*ast.FuncDecl)
			if !ok || fn.Recv != nil {
				continue
			}
			match := named.FindStringSubmatch(fn.Name.Name)
			if match != nil && !cited[match[1]][pkg+"."+fn.Name.Name] {
				missing = append(missing, pkg+"."+fn.Name.Name)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(missing)
	for _, name := range missing {
		t.Errorf("%s is named after a Section 66 ID but is not cited for it", name)
	}
}
