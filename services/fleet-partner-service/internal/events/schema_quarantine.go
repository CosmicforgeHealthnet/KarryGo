package events

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"strings"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
)

// Section 66 EVT-003: an inbound event whose required schema version is newer
// than the version this service understands is never applied and never
// silently dropped. It is quarantined: recorded as a FAILED inbox entry, which
// the migration-000127 trigger turns into an open dead_letter_messages entry
// (the operator's alert surface), and counted on
// fleet_partner_inbox_deliveries_total{result="quarantined"}. Only the event
// identity and the payload hash are kept; the payload itself never is.

// InboxErrorUnsupportedSchema is the redacted error code stored on a
// quarantined inbox entry and returned to the producer.
const InboxErrorUnsupportedSchema = "unsupported_schema_version"

// ErrUnsupportedSchemaVersion means the event declares a schema version newer
// than this consumer supports. It is a permanent rejection: retrying the same
// event can never succeed until this service is upgraded.
var ErrUnsupportedSchemaVersion = errors.New("events: unsupported schema version")

// SupportedSchemaVersion is the newest schema version this service applies for
// eventType: the registered definition's version, else the ".vN" suffix of the
// name, else 1.
func SupportedSchemaVersion(eventType string) int {
	if def, ok := Lookup(eventType); ok {
		return def.SchemaVersion
	}
	if version := versionSuffix(eventType); version > 0 {
		return version
	}
	return 1
}

// IsFutureSchemaVersion reports whether schemaVersion is newer than the version
// this service supports for eventType.
func IsFutureSchemaVersion(eventType string, schemaVersion int) bool {
	return schemaVersion > SupportedSchemaVersion(eventType)
}

// IsFutureVersionName reports whether eventType names a newer ".vN" revision of
// an event family this service knows at a lower version (for example
// "trip.completed.v2" when only "trip.completed.v1" is known). known decides
// which names are understood.
func IsFutureVersionName(eventType string, known func(string) bool) bool {
	version := versionSuffix(eventType)
	if version < 2 {
		return false
	}
	base := eventType[:strings.LastIndex(eventType, ".v")]
	for lower := 1; lower < version; lower++ {
		if known(base + ".v" + strconv.Itoa(lower)) {
			return true
		}
	}
	return false
}

// versionSuffix returns N for a name ending in ".vN", else 0.
func versionSuffix(eventType string) int {
	if !hasVersionSuffix(eventType) {
		return 0
	}
	version, err := strconv.Atoi(eventType[strings.LastIndex(eventType, ".v")+2:])
	if err != nil {
		return 0
	}
	return version
}

// Quarantine records an event this consumer refuses to apply as a FAILED inbox
// entry with a redacted error code. It never overwrites an existing entry for
// the same event id, and it changes no domain state. A later delivery of the
// same event (after an upgrade or an operator replay) reclaims the entry
// through Begin, which also resolves the dead-letter register entry.
func (r *InboxRepository) Quarantine(ctx context.Context, q database.Querier, consumerName string,
	eventID string, eventType string, schemaVersion int, payload []byte, errorCode string) error {
	if strings.TrimSpace(consumerName) == "" || strings.TrimSpace(eventID) == "" {
		return fmt.Errorf("inbox: quarantine needs a consumer and an event id")
	}
	if q == nil {
		q = r.db
	}
	if schemaVersion < 1 {
		schemaVersion = 1
	}
	if strings.TrimSpace(eventType) == "" {
		eventType = "unknown"
	}
	if len(errorCode) > 100 {
		errorCode = errorCode[:100]
	}
	if _, err := q.Exec(ctx, `
		INSERT INTO fleet_partner_inbox
			(consumer_name, event_id, event_type, schema_version, payload_hash, received_at, status, error_code)
		VALUES ($1, $2, $3, $4, $5, now(), $6, $7)
		ON CONFLICT (consumer_name, event_id) DO NOTHING`,
		consumerName, eventID, eventType, schemaVersion, HashPayload(payload), InboxStatusFailed, errorCode,
	); err != nil {
		return fmt.Errorf("inbox: quarantine entry: %w", err)
	}
	recordInboxDelivery(consumerName, "quarantined")
	return nil
}
