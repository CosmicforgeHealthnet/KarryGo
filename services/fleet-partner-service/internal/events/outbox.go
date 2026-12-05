package events

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/redact"
)

// Outbox statuses.
const (
	OutboxStatusPending      = "PENDING"
	OutboxStatusPublished    = "PUBLISHED"
	OutboxStatusDeadLettered = "DEAD_LETTERED"
)

// DefaultOutboxMaxAttempts bounds publication retries before dead-lettering.
const DefaultOutboxMaxAttempts = 10

// OutboxRecord is one durable event awaiting publication.
type OutboxRecord struct {
	ID             string
	EventType      string
	SchemaVersion  int
	AggregateType  string
	AggregateID    string
	OrganizationID string
	Payload        json.RawMessage
	Headers        json.RawMessage
	Status         string
	AvailableAt    time.Time
	Attempts       int
	LeaseOwner     string
	LeaseExpiresAt *time.Time
	CreatedAt      time.Time
	PublishedAt    *time.Time
	LastError      string
}

// Publisher delivers a claimed outbox record to the platform event transport.
type Publisher interface {
	Publish(ctx context.Context, record OutboxRecord) error
}

// ErrPublisherNotConfigured is returned by DisabledPublisher: the repository
// has no event broker yet, so publication fails loudly and events stay
// durably PENDING — they are never silently discarded.
var ErrPublisherNotConfigured = errors.New("events: outbox publisher is not configured")

// DisabledPublisher is the explicit no-transport adapter.
type DisabledPublisher struct{}

// Publish always fails with ErrPublisherNotConfigured.
func (DisabledPublisher) Publish(context.Context, OutboxRecord) error {
	return ErrPublisherNotConfigured
}

// OutboxRepository stores and claims outbox records.
type OutboxRepository struct {
	db database.Querier
}

// NewOutboxRepository wires the repository over a pool or transaction.
func NewOutboxRepository(db database.Querier) *OutboxRepository {
	return &OutboxRepository{db: db}
}

// Append writes an event to the outbox. Call it with the same transaction as
// the domain mutation that produced the event.
//
// Append is the single choke point every event passes through, so it also:
//   - fills the Section 61 context (actor, requestId, causationId,
//     traceparent, backfill) from ctx when the caller left it empty
//     (internal/platform/eventctx), so existing publish call sites gain the
//     fields without changing shape;
//   - stores the Section 61 wire name next to the stored domain name;
//   - fans the event out, in the same statement, to every enabled consumer
//     service whose allowlist matches (fleet_partner_event_deliveries), so a
//     delivery exists if and only if the event committed.
func (r *OutboxRepository) Append(ctx context.Context, q database.Querier, envelope Envelope) error {
	envelope = EnrichFromContext(ctx, envelope)
	enriched, err := enrichPlatformReferences(ctx, q, envelope)
	if err != nil {
		return err
	}
	envelope = enriched
	headers, err := json.Marshal(map[string]string{
		"correlationId": envelope.CorrelationID,
		"producer":      envelope.Producer,
	})
	if err != nil {
		return fmt.Errorf("outbox: marshal headers: %w", err)
	}
	full, err := json.Marshal(envelope)
	if err != nil {
		return fmt.Errorf("outbox: marshal envelope: %w", err)
	}
	wireName := Section61NameFor(envelope.EventType, envelope.Payload)
	_, err = q.Exec(ctx, `
		WITH appended AS (
			INSERT INTO fleet_partner_outbox
				(id, event_type, schema_version, aggregate_type, aggregate_id, organization_id,
				 payload, headers, status, available_at, attempts, created_at, section61_event_type)
			VALUES ($1, $2, $3, $4, $5, NULLIF($6, ''), $7, $8, $9, now(), 0, now(), $10)
			RETURNING id
		)
		INSERT INTO fleet_partner_event_deliveries
			(consumer, event_id, event_type, aggregate_type, aggregate_id, aggregate_version,
			 organization_id, backfill)
		SELECT c.name, appended.id, $10, $4, $5, $11, NULLIF($6, ''), $12
		FROM appended
		JOIN fleet_partner_event_consumers c ON c.enabled
		WHERE EXISTS (
			SELECT 1 FROM fleet_partner_event_consumer_patterns p
			WHERE p.consumer = c.name
			  AND (p.pattern = '*' OR p.pattern = $10
			       OR (right(p.pattern, 2) = '.*' AND left($10, length(p.pattern) - 1) = left(p.pattern, length(p.pattern) - 1)))
		)`,
		envelope.EventID, envelope.EventType, envelope.SchemaVersion,
		envelope.AggregateType, envelope.AggregateID, envelope.OrganizationID,
		full, headers, OutboxStatusPending, wireName, envelope.AggregateVersion,
		envelope.Metadata.Backfill,
	)
	if err != nil {
		return fmt.Errorf("outbox: append: %w", err)
	}
	return nil
}

// enrichPlatformReferences adds the platform identifiers consumer services
// need to act on Fleet eligibility events (W7/W8): asset events carry
// data.platformVehicleReference when the asset is linked to a platform
// vehicle, membership events carry data.membershipId, data.providerId,
// data.providerService and data.serviceCategory. Fields a publisher already
// set are never overwritten, public-integration events are left untouched
// (organization webhooks get exactly their documented payload), and a
// missing row simply adds nothing.
func enrichPlatformReferences(ctx context.Context, q database.Querier, envelope Envelope) (Envelope, error) {
	if IsPublicIntegration(envelope.EventType) || envelope.OrganizationID == "" || len(envelope.Payload) == 0 || envelope.Payload[0] != '{' {
		return envelope, nil
	}
	var add map[string]any
	switch envelope.AggregateType {
	case "asset":
		var vehicle string
		err := q.QueryRow(ctx, `SELECT platform_vehicle_id FROM fleet_partner_assets WHERE organization_id = $1 AND id = $2`,
			envelope.OrganizationID, envelope.AggregateID).Scan(&vehicle)
		if err == nil && vehicle != "" {
			add = map[string]any{"platformVehicleReference": vehicle}
		}
	case "provider_membership":
		var service, category string
		var provider *string
		err := q.QueryRow(ctx, `SELECT provider_service, service_category, provider_id
			FROM fleet_partner_organization_provider_memberships WHERE organization_id = $1 AND id = $2`,
			envelope.OrganizationID, envelope.AggregateID).Scan(&service, &category, &provider)
		if err == nil {
			add = map[string]any{"membershipId": envelope.AggregateID, "providerService": service, "serviceCategory": category}
			if provider != nil && *provider != "" {
				add["providerId"] = *provider
			}
		}
	}
	if len(add) == 0 {
		return envelope, nil
	}
	var payload map[string]json.RawMessage
	if err := json.Unmarshal(envelope.Payload, &payload); err != nil {
		return envelope, nil
	}
	changed := false
	for key, value := range add {
		if _, present := payload[key]; present {
			continue
		}
		raw, err := json.Marshal(value)
		if err != nil {
			return envelope, err
		}
		payload[key] = raw
		changed = true
	}
	if !changed {
		return envelope, nil
	}
	merged, err := json.Marshal(payload)
	if err != nil {
		return envelope, err
	}
	envelope.Payload = merged
	return envelope, nil
}

// EnrichFromContext fills the Section 61 context fields an envelope builder
// left empty from the request/job context. Explicit values always win.
func EnrichFromContext(ctx context.Context, envelope Envelope) Envelope {
	cause := eventctx.Resolve(ctx)
	if envelope.Actor.Type == "" || (envelope.Actor.Type == eventctx.ActorSystem && envelope.Actor.ID == "") {
		envelope.Actor = EnvelopeActor{Type: cause.ActorType, ID: cause.ActorID}
	}
	if envelope.RequestID == "" {
		envelope.RequestID = cause.RequestID
	}
	if envelope.CorrelationID == "" {
		envelope.CorrelationID = cause.CorrelationID
	}
	if envelope.CausationID == "" {
		envelope.CausationID = cause.CausationID
	}
	if envelope.Traceparent == "" {
		envelope.Traceparent = cause.Traceparent
	}
	if cause.Backfill {
		envelope.Metadata.Backfill = true
	}
	if envelope.Metadata.Classification == "" || envelope.Metadata.RetentionClass == "" {
		defaults := DefaultMetadata(envelope.EventType)
		if envelope.Metadata.Classification == "" {
			envelope.Metadata.Classification = defaults.Classification
		}
		if envelope.Metadata.RetentionClass == "" {
			envelope.Metadata.RetentionClass = defaults.RetentionClass
		}
	}
	return envelope
}

// ClaimBatch leases up to limit due PENDING records for owner using
// FOR UPDATE SKIP LOCKED so concurrent publishers never double-claim.
func (r *OutboxRepository) ClaimBatch(ctx context.Context, owner string, leaseFor time.Duration, limit int) ([]OutboxRecord, error) {
	return r.ClaimBatchFor(ctx, owner, leaseFor, limit, Route{})
}

// Route picks which event types a worker delivers. Only lists the types it
// may claim (empty: any); Except lists types left to another worker.
type Route struct {
	Only, Except []string
}

// ClaimBatchFor is ClaimBatch restricted to route's event types, so each
// destination has its own worker and a slow one never holds up the rest.
func (r *OutboxRepository) ClaimBatchFor(ctx context.Context, owner string, leaseFor time.Duration, limit int, route Route) ([]OutboxRecord, error) {
	only, except := route.Only, route.Except
	if only == nil {
		only = []string{}
	}
	if except == nil {
		except = []string{}
	}
	rows, err := r.db.Query(ctx, `
		UPDATE fleet_partner_outbox SET
			lease_owner = $1,
			lease_expires_at = now() + $2::interval
		WHERE id IN (
			SELECT id FROM fleet_partner_outbox
			WHERE status = $3
			  AND available_at <= now()
			  AND (lease_expires_at IS NULL OR lease_expires_at < now())
			  AND (COALESCE(cardinality($5::text[]),0) = 0 OR event_type = ANY($5::text[]))
			  AND NOT (event_type = ANY($6::text[]))
			  -- Section 61 ordering: never publish an aggregate's event while
			  -- an earlier event of the same aggregate is still pending. The
			  -- check is scoped to this worker's route: ordering matters per
			  -- destination, and a slow destination must not hold up another.
			  AND NOT EXISTS (
				SELECT 1 FROM fleet_partner_outbox earlier
				WHERE earlier.status = $3
				  AND earlier.aggregate_type = fleet_partner_outbox.aggregate_type
				  AND earlier.aggregate_id = fleet_partner_outbox.aggregate_id
				  AND earlier.seq < fleet_partner_outbox.seq
				  AND (COALESCE(cardinality($5::text[]),0) = 0 OR earlier.event_type = ANY($5::text[]))
				  AND NOT (earlier.event_type = ANY($6::text[]))
			  )
			ORDER BY seq
			LIMIT $4
			FOR UPDATE SKIP LOCKED
		)
		RETURNING id, event_type, schema_version, aggregate_type, aggregate_id,
			COALESCE(organization_id, ''), payload, headers, status, available_at,
			attempts, COALESCE(lease_owner, ''), lease_expires_at, created_at,
			published_at, COALESCE(last_error_redacted, '')`,
		owner, durationToInterval(leaseFor), OutboxStatusPending, limit, only, except,
	)
	if err != nil {
		return nil, fmt.Errorf("outbox: claim batch: %w", err)
	}
	defer rows.Close()

	var records []OutboxRecord
	for rows.Next() {
		var record OutboxRecord
		if err := rows.Scan(
			&record.ID, &record.EventType, &record.SchemaVersion, &record.AggregateType,
			&record.AggregateID, &record.OrganizationID, &record.Payload, &record.Headers,
			&record.Status, &record.AvailableAt, &record.Attempts, &record.LeaseOwner,
			&record.LeaseExpiresAt, &record.CreatedAt, &record.PublishedAt, &record.LastError,
		); err != nil {
			return nil, fmt.Errorf("outbox: scan claimed record: %w", err)
		}
		records = append(records, record)
	}
	return records, rows.Err()
}

// MarkPublished finalizes a successfully published record (owner-only).
func (r *OutboxRepository) MarkPublished(ctx context.Context, owner string, id string) error {
	tag, err := r.db.Exec(ctx, `
		UPDATE fleet_partner_outbox SET
			status = $1, published_at = now(), lease_owner = NULL, lease_expires_at = NULL
		WHERE id = $2 AND lease_owner = $3`,
		OutboxStatusPublished, id, owner,
	)
	if err != nil {
		return fmt.Errorf("outbox: mark published: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return fmt.Errorf("outbox: record %s is not leased by %s", id, owner)
	}
	return nil
}

// MarkFailed records a redacted failure, schedules a retry with backoff, and
// dead-letters after maxAttempts.
func (r *OutboxRepository) MarkFailed(ctx context.Context, owner string, id string, publishErr error, maxAttempts int) error {
	redacted := redactError(publishErr)
	tag, err := r.db.Exec(ctx, `
		UPDATE fleet_partner_outbox SET
			attempts = attempts + 1,
			last_error_redacted = $1,
			status = CASE WHEN attempts + 1 >= $2 THEN $3 ELSE status END,
			available_at = now() + make_interval(secs => LEAST(300, power(2, attempts + 1))),
			lease_owner = NULL,
			lease_expires_at = NULL
		WHERE id = $4 AND lease_owner = $5`,
		redacted, maxAttempts, OutboxStatusDeadLettered, id, owner,
	)
	if err != nil {
		return fmt.Errorf("outbox: mark failed: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return fmt.Errorf("outbox: record %s is not leased by %s", id, owner)
	}
	return nil
}

// PendingCount reports backlog size for metrics.
func (r *OutboxRepository) PendingCount(ctx context.Context) (int64, error) {
	var count int64
	err := r.db.QueryRow(ctx,
		`SELECT count(*) FROM fleet_partner_outbox WHERE status = $1`, OutboxStatusPending,
	).Scan(&count)
	return count, err
}

// OldestPendingAge reports how long the oldest still-PENDING record has been
// waiting, or zero when the outbox has no backlog. This is the age signal a
// readiness/alerting policy needs on top of PendingCount: a growing count
// alone does not distinguish "busy but keeping up" from "stalled," but the
// age of the single oldest row does.
func (r *OutboxRepository) OldestPendingAge(ctx context.Context) (time.Duration, error) {
	var oldest *time.Time
	err := r.db.QueryRow(ctx,
		`SELECT min(created_at) FROM fleet_partner_outbox WHERE status = $1`, OutboxStatusPending,
	).Scan(&oldest)
	if err != nil {
		return 0, err
	}
	if oldest == nil {
		return 0, nil
	}
	return time.Since(*oldest), nil
}

// StaleCount reports how many PENDING records have sat unpublished longer
// than olderThan.
//
// A nonzero, growing PENDING count alone (PendingCount) does not by itself
// distinguish "the worker is healthy and simply busy" from "the transport
// has been down for an hour and nothing is moving" — age is what makes that
// distinction, and this is the read-back a reconciliation/alerting loop
// needs to tell the two apart.
func (r *OutboxRepository) StaleCount(ctx context.Context, olderThan time.Duration) (int64, error) {
	var count int64
	err := r.db.QueryRow(ctx, `
		SELECT count(*) FROM fleet_partner_outbox
		WHERE status = $1 AND created_at < now() - $2::interval`,
		OutboxStatusPending, durationToInterval(olderThan)).Scan(&count)
	return count, err
}

// ErrOutboxRecordNotFound covers "no such record" for outbox operator
// operations.
var ErrOutboxRecordNotFound = errors.New("events: outbox record not found")

// ReplayDeadLettered returns one dead-lettered record to the pending queue:
// attempts and the redacted error are cleared, and it becomes claimable
// again on the worker's next poll. Refused (ErrOutboxRecordNotFound) unless
// the record is currently DEAD_LETTERED, so replaying an id twice, or a
// record still mid-retry, is a no-op rather than a silent double-queue.
//
// Every other durable-worker subsystem in this service (document
// reconciliation cases, document deletion requests, bulk imports, exports)
// already has this same recovery path; the outbox worker — the newest of
// them to gain a real transport — did not.
func (r *OutboxRepository) ReplayDeadLettered(ctx context.Context, id string) error {
	tag, err := r.db.Exec(ctx, `
		UPDATE fleet_partner_outbox SET
			status = $1, attempts = 0, available_at = now(), last_error_redacted = '',
			lease_owner = NULL, lease_expires_at = NULL
		WHERE id = $2 AND status = $3`,
		OutboxStatusPending, id, OutboxStatusDeadLettered)
	if err != nil {
		return fmt.Errorf("events: replay dead-lettered outbox record: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrOutboxRecordNotFound
	}
	return nil
}

// ListDeadLettered returns dead-lettered records for operator review,
// newest first.
func (r *OutboxRepository) ListDeadLettered(ctx context.Context, limit int) ([]OutboxRecord, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	rows, err := r.db.Query(ctx, `
		SELECT id, event_type, schema_version, aggregate_type, aggregate_id,
			COALESCE(organization_id, ''), payload, headers, status, available_at,
			attempts, COALESCE(lease_owner, ''), lease_expires_at, created_at,
			published_at, COALESCE(last_error_redacted, '')
		FROM fleet_partner_outbox
		WHERE status = $1
		ORDER BY created_at DESC
		LIMIT $2`, OutboxStatusDeadLettered, limit)
	if err != nil {
		return nil, fmt.Errorf("events: list dead-lettered outbox records: %w", err)
	}
	defer rows.Close()

	records := []OutboxRecord{}
	for rows.Next() {
		var record OutboxRecord
		if err := rows.Scan(
			&record.ID, &record.EventType, &record.SchemaVersion, &record.AggregateType,
			&record.AggregateID, &record.OrganizationID, &record.Payload, &record.Headers,
			&record.Status, &record.AvailableAt, &record.Attempts, &record.LeaseOwner,
			&record.LeaseExpiresAt, &record.CreatedAt, &record.PublishedAt, &record.LastError,
		); err != nil {
			return nil, fmt.Errorf("events: scan dead-lettered outbox record: %w", err)
		}
		records = append(records, record)
	}
	return records, rows.Err()
}

// redactError trims error text to a bounded, credential-free summary.
func redactError(err error) string {
	if err == nil {
		return ""
	}
	return redact.Text(err.Error())
}

func durationToInterval(d time.Duration) string {
	return fmt.Sprintf("%d seconds", int64(d.Seconds()))
}
