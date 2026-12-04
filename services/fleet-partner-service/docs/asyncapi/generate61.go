//go:build ignore

// Generates section61-events.asyncapi.json from events.Section61Catalogue.
// Run: go run docs/asyncapi/generate61.go
package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
)

type M = map[string]any

func main() {
	messages := M{}
	refs := []any{}
	add := func(name string, family bool) {
		meta := events.DefaultMetadata(name)
		key := name
		if family {
			key = name + "*"
		}
		messages[key] = M{"name": key, "title": key, "contentType": "application/json",
			"payload":      M{"$ref": "#/components/schemas/Section61Envelope"},
			"x-event-type": key, "x-family": family,
			"x-classification": meta.Classification, "x-retention-class": meta.RetentionClass}
		refs = append(refs, M{"$ref": "#/components/messages/" + key})
	}
	for _, name := range events.Section61Catalogue() {
		add(name, false)
	}
	for _, family := range events.Section61Families() {
		add(family, true)
	}
	spec := M{
		"asyncapi": "2.6.0",
		"info": M{"title": "KarryGo Fleet Section 61 Event Catalogue", "version": "61.1.0",
			"description": "Every event fleet-partner-service produces, by Section 61 name (no version suffix; the version is schemaVersion). Delivered over HMAC-signed HTTP (ADR-005) to each subscribed consumer at POST /internal/fleet-events/v1/events; see docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md. Names ending in '*' are dynamic families whose final segment is a runtime state."},
		"defaultContentType": "application/json",
		"channels": M{events.ConsumerEventPath: M{
			"description": "Signed with shared/go/serviceauth (caller fleet-partner-service). 2xx accept (also for a duplicate eventId), 4xx permanent (except 408/425/429), 5xx and timeouts retried.",
			"bindings":    M{"http": M{"type": "request", "method": "POST"}},
			"subscribe":   M{"message": M{"oneOf": refs}}}},
		"components": M{"messages": messages, "schemas": M{"Section61Envelope": envelopeSchema()}},
	}
	raw, _ := json.MarshalIndent(spec, "", "  ")
	raw = append(raw, '\n')
	_, file, _, _ := runtime.Caller(0)
	if err := os.WriteFile(filepath.Join(filepath.Dir(file), "section61-events.asyncapi.json"), raw, 0o644); err != nil {
		panic(err)
	}
}

func envelopeSchema() M {
	str := M{"type": "string"}
	return M{"type": "object", "additionalProperties": true,
		"required": []string{"eventId", "eventType", "schemaVersion", "occurredAt", "producer", "aggregate", "actor", "correlationId", "data", "metadata"},
		"properties": M{
			"eventId": str, "eventType": M{"type": "string", "pattern": `^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$`},
			"schemaVersion": M{"type": "integer", "minimum": 1}, "occurredAt": M{"type": "string", "format": "date-time"},
			"producer": M{"type": "string", "const": "fleet-partner-service"},
			"aggregate": M{"type": "object", "required": []string{"type", "id", "version"},
				"properties": M{"type": str, "id": str, "version": M{"type": "integer"}}},
			"organizationId": str,
			"actor": M{"type": "object", "required": []string{"type"},
				"properties": M{"type": M{"type": "string", "enum": []string{"staff", "provider", "service", "system", "customer", "operator"}}, "id": str}},
			"requestId": str, "correlationId": str, "causationId": str, "traceparent": str,
			"data": M{"type": "object"},
			"metadata": M{"type": "object", "required": []string{"classification", "retentionClass", "backfill"},
				"properties": M{"classification": M{"type": "string", "enum": []string{"public", "internal", "confidential", "restricted"}},
					"retentionClass": M{"type": "string", "enum": []string{"operational", "financial", "audit", "personal"}},
					"backfill":       M{"type": "boolean"}}},
		}}
}
