// Package section61contract proves the Section 61 event catalogue
// (events.Section61Catalogue, docs/asyncapi/section61-events.asyncapi.json)
// covers every event type fleet-partner-service emits.
package section61contract

import (
	"encoding/json"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strings"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	_ "cosmicforge/logistics/services/fleet-partner-service/internal/features/documents/usecases"
)

func moduleRoot(t *testing.T) string {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..")
}

var (
	// X3: raw-string (backtick) literals count too; training.expired and
	// shift_assignment.no_show were emitted from a backtick table and missed.
	literalEvent = regexp.MustCompile("[`\"]((?:[a-z][a-z0-9_]*\\.)+[a-z0-9_]+)\\.v1[`\"]")
	dynamicEvent = regexp.MustCompile(`"((?:[a-z][a-z0-9_]*\.)+)" ?\+`)
)

// consumed reports whether a stored name is an event Fleet only consumes.
func consumed(storedName string) bool {
	// Platform request and trip events are produced by the execution
	// services; Fleet only ingests them (some are not in the Section 26
	// registry because they arrive over the HTTP ingest path only).
	if strings.HasPrefix(storedName, "platform.request.") || strings.HasPrefix(storedName, "trip.") {
		return true
	}
	def, ok := events.Lookup(storedName)
	return ok && def.Direction == events.Consumed
}

// TestEveryEmittedEventTypeIsCatalogued scans every non-test Go file for
// event-type literals and dynamic families and requires each Section 61
// wire name to be in the catalogue.
func TestEveryEmittedEventTypeIsCatalogued(t *testing.T) {
	root := moduleRoot(t)
	var missing []string
	seen := map[string]bool{}
	err := filepath.WalkDir(filepath.Join(root, "internal"), func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return err
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		source := string(raw)
		for _, match := range literalEvent.FindAllStringSubmatch(source, -1) {
			stored := match[1] + ".v1"
			if consumed(stored) || seen[stored] {
				continue
			}
			seen[stored] = true
			if wire := events.Section61Name(stored); !events.InSection61Catalogue(wire) {
				missing = append(missing, stored+" -> "+wire)
			}
		}
		for _, match := range dynamicEvent.FindAllStringSubmatch(source, -1) {
			line := match[0]
			idx := strings.Index(source, line)
			tail := source[idx:min(len(source), idx+160)]
			if !strings.Contains(tail, `".v1"`) {
				continue
			}
			family := events.Section61Name(match[1] + "x.v1")
			family = strings.TrimSuffix(family, "x")
			// A narrower catalogued family (fleet.finance. for "fleet."+action
			// where every action is finance.*) satisfies a broad literal.
			if !hasFamilyPrefix(events.Section61Families(), family) {
				missing = append(missing, "dynamic "+match[1]+"* -> "+family+"*")
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(missing)
	for _, m := range missing {
		t.Errorf("emitted event not in the Section 61 catalogue: %s", m)
	}
}

// TestPayloadQualifiedNamesAreCatalogued proves every Section 61 name a
// payload-qualified rule (ADR-019) can produce is catalogued and in Section
// 61 form, and that each rule's source is a stored name Fleet emits.
func TestPayloadQualifiedNamesAreCatalogued(t *testing.T) {
	for _, name := range events.Section61QualifiedNames() {
		if !events.InSection61Catalogue(name) {
			t.Errorf("payload-qualified name %q is not catalogued", name)
		}
		if events.Section61Name(name) != name {
			t.Errorf("payload-qualified name %q is not in Section 61 form", name)
		}
	}
	root := moduleRoot(t)
	var source strings.Builder
	_ = filepath.WalkDir(filepath.Join(root, "internal"), func(path string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.HasSuffix(path, ".go") && !strings.HasSuffix(path, "_test.go") &&
			!strings.Contains(path, "section61_qualified.go") {
			raw, _ := os.ReadFile(path)
			source.Write(raw)
		}
		return nil
	})
	for _, stored := range events.Section61QualifiedSources() {
		if !strings.Contains(source.String(), stored+".v1") && !strings.Contains(source.String(), stored+"\"") {
			t.Errorf("payload-qualified rule source %q is not emitted anywhere", stored)
		}
	}
}

// TestAsyncAPIMatchesCatalogue proves the AsyncAPI document lists exactly the
// catalogue and families (regenerate with go run docs/asyncapi/generate61.go).
func TestAsyncAPIMatchesCatalogue(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(moduleRoot(t), "docs", "asyncapi", "section61-events.asyncapi.json"))
	if err != nil {
		t.Fatal(err)
	}
	var spec struct {
		Channels   map[string]any `json:"channels"`
		Components struct {
			Messages map[string]any `json:"messages"`
			Schemas  map[string]struct {
				Required []string `json:"required"`
			} `json:"schemas"`
		} `json:"components"`
	}
	if err := json.Unmarshal(raw, &spec); err != nil {
		t.Fatal(err)
	}
	if _, ok := spec.Channels[events.ConsumerEventPath]; !ok {
		t.Fatalf("channel %s missing", events.ConsumerEventPath)
	}
	want := map[string]bool{}
	for _, name := range events.Section61Catalogue() {
		want[name] = true
	}
	for _, family := range events.Section61Families() {
		want[family+"*"] = true
	}
	for name := range spec.Components.Messages {
		if !want[name] {
			t.Errorf("AsyncAPI documents %q which is not in the catalogue", name)
		}
		delete(want, name)
	}
	for name := range want {
		t.Errorf("catalogue entry %q is missing from the AsyncAPI document", name)
	}
	required := strings.Join(spec.Components.Schemas["Section61Envelope"].Required, ",")
	for _, field := range []string{"eventId", "eventType", "schemaVersion", "occurredAt", "producer", "aggregate", "actor", "correlationId", "data", "metadata"} {
		if !strings.Contains(required, field) {
			t.Errorf("envelope schema does not require %s", field)
		}
	}
}

// TestCatalogueNamesAreSection61Form proves no catalogue name carries a
// version suffix or a pre-rename prefix.
func TestCatalogueNamesAreSection61Form(t *testing.T) {
	for _, name := range events.Section61Catalogue() {
		if events.Section61Name(name) != name {
			t.Errorf("catalogue name %q is not in Section 61 form (%q)", name, events.Section61Name(name))
		}
	}
}

func hasFamilyPrefix(list []string, value string) bool {
	for _, item := range list {
		if strings.HasPrefix(item, value) {
			return true
		}
	}
	return false
}
