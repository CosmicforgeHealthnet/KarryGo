package events

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Signed HTTP event delivery (ADR-005, Sections 60-62).
//
// Every committed outbox event is fanned out (in the appending statement) to
// the delivery rows of each subscribed consumer service. This file owns those
// rows: per-consumer claiming in aggregate-version order, success and
// failure bookkeeping, and the audited operator controls (pause/resume a
// consumer, replay one delivery, replay an event range as a backfill).

// Delivery statuses.
const (
	DeliveryStatusPending      = "PENDING"
	DeliveryStatusDelivered    = "DELIVERED"
	DeliveryStatusDeadLettered = "DEAD_LETTERED"
)

// ConsumerEventPath is the path every consumer mounts at its root.
const ConsumerEventPath = "/internal/fleet-events/v1/events"

// DefaultDeliveryMaxAttempts bounds per-consumer delivery retries.
const DefaultDeliveryMaxAttempts = 12

// MaxReplayRange bounds how many events one range replay may queue per
// consumer; larger backfills are split into several audited requests.
const MaxReplayRange = 10000

// ErrConsumerNotFound is returned for an unknown consumer name.
var ErrConsumerNotFound = errors.New("events: event consumer not found")

// ErrDeliveryNotFound is returned when a delivery is absent or not in the
// state the operation requires.
var ErrDeliveryNotFound = errors.New("events: event delivery not found")

// Subscription is one configured consumer service.
type Subscription struct {
	Name     string
	BaseURL  string
	Patterns []string
	Secret   []byte
}

// ParseSubscriptions parses FLEET_EVENT_CONSUMERS
// ("name|http://origin|pattern,pattern;name2|...|*") and attaches the secrets
// from FLEET_EVENT_CONSUMER_SECRETS ("name=secret,...").
func ParseSubscriptions(consumers string, secrets map[string][]byte) ([]Subscription, error) {
	var out []Subscription
	seen := map[string]bool{}
	for _, entry := range strings.Split(consumers, ";") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		parts := strings.Split(entry, "|")
		if len(parts) != 3 {
			return nil, fmt.Errorf("event consumer %q must be name|baseURL|patterns", entry)
		}
		name := strings.TrimSpace(parts[0])
		base := strings.TrimRight(strings.TrimSpace(parts[1]), "/")
		if name == "" || seen[name] {
			return nil, fmt.Errorf("event consumer name %q is empty or duplicated", name)
		}
		seen[name] = true
		parsed, err := url.Parse(base)
		if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" || (parsed.Path != "" && parsed.Path != "/") {
			return nil, fmt.Errorf("event consumer %s base URL must be a bare http(s) origin", name)
		}
		var patterns []string
		for _, pattern := range strings.Split(parts[2], ",") {
			pattern = strings.TrimSpace(pattern)
			if pattern == "" {
				continue
			}
			patterns = append(patterns, NormalizeEventPattern(pattern))
		}
		if len(patterns) == 0 {
			return nil, fmt.Errorf("event consumer %s needs at least one event-type pattern", name)
		}
		secret := secrets[name]
		if len(secret) == 0 {
			return nil, fmt.Errorf("event consumer %s has no secret in FLEET_EVENT_CONSUMER_SECRETS", name)
		}
		out = append(out, Subscription{Name: name, BaseURL: base, Patterns: patterns, Secret: secret})
	}
	return out, nil
}

// NormalizeEventPattern rewrites an allowlist pattern into Section 61 form:
// "*" stays, "family.*" has its family renamed, an exact name is renamed.
func NormalizeEventPattern(pattern string) string {
	pattern = strings.TrimSpace(pattern)
	switch {
	case pattern == "*" || pattern == "":
		return pattern
	case strings.HasSuffix(pattern, ".*"):
		renamed := Section61Name(strings.TrimSuffix(pattern, "*") + "x")
		return strings.TrimSuffix(renamed, "x") + "*"
	default:
		return Section61Name(pattern)
	}
}

// Delivery is one claimed (or listed) per-consumer delivery.
type Delivery struct {
	ID               int64
	Consumer         string
	EventID          string
	EventType        string
	AggregateType    string
	AggregateID      string
	AggregateVersion int64
	OrganizationID   string
	Status           string
	Attempts         int
	AvailableAt      time.Time
	LastStatusCode   int
	LastError        string
	Backfill         bool
	CreatedAt        time.Time
	DeliveredAt      *time.Time
	DeadLetteredAt   *time.Time
	// StoredEnvelope is the outbox payload (stored shape); set on claim.
	StoredEnvelope json.RawMessage
}

// ConsumerStatus summarizes one consumer for operators.
type ConsumerStatus struct {
	Name                 string     `json:"name"`
	BaseURL              string     `json:"baseUrl"`
	Enabled              bool       `json:"enabled"`
	Paused               bool       `json:"paused"`
	PausedReason         string     `json:"pausedReason,omitempty"`
	PausedBy             string     `json:"pausedBy,omitempty"`
	PausedAt             *time.Time `json:"pausedAt,omitempty"`
	Patterns             []string   `json:"patterns"`
	Pending              int64      `json:"pending"`
	DeadLettered         int64      `json:"deadLettered"`
	OldestPendingSeconds float64    `json:"oldestPendingAgeSeconds"`
	LastDeliveredEventID string     `json:"lastDeliveredEventId,omitempty"`
	LastDeliveredAt      *time.Time `json:"lastDeliveredAt,omitempty"`
}

// OperatorAction identifies who asked for an audited operator change.
type OperatorAction struct {
	OperatorService string
	ActorReference  string
	Reason          string
	RequestID       string
}

func (a OperatorAction) validate() error {
	reason := strings.TrimSpace(a.Reason)
	if len(reason) < 3 || len(reason) > 500 {
		return fmt.Errorf("events: an operator reason of 3-500 characters is required")
	}
	if strings.TrimSpace(a.OperatorService) == "" {
		return fmt.Errorf("events: operator service is required")
	}
	return nil
}

// RecordOperatorAudit appends one platform operator audit row using q.
func RecordOperatorAudit(ctx context.Context, q database.Querier, action OperatorAction, verb, targetType, targetID string, details map[string]any) error {
	if err := action.validate(); err != nil {
		return err
	}
	if details == nil {
		details = map[string]any{}
	}
	raw, err := json.Marshal(details)
	if err != nil {
		return err
	}
	_, err = q.Exec(ctx, `INSERT INTO fleet_partner_platform_operator_audit
		(id, operator_service, actor_reference, action, target_type, target_id, reason, request_id, details)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)`, ids.New("poa"), action.OperatorService,
		action.ActorReference, verb, targetType, targetID, strings.TrimSpace(action.Reason), action.RequestID, raw)
	if err != nil {
		return fmt.Errorf("events: record operator audit: %w", err)
	}
	return nil
}

// DeliveryRepository owns per-consumer delivery state.
type DeliveryRepository struct {
	pool *pgxpool.Pool
}

// NewDeliveryRepository wires the repository.
func NewDeliveryRepository(pool *pgxpool.Pool) *DeliveryRepository {
	return &DeliveryRepository{pool: pool}
}

// SyncConsumers mirrors the configured subscriptions: listed consumers are
// upserted and enabled with exactly the configured patterns; consumers no
// longer configured are disabled (their history is kept). Pause state is an
// operator decision and is never changed by configuration.
func (r *DeliveryRepository) SyncConsumers(ctx context.Context, subscriptions []Subscription) error {
	return database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		names := make([]string, 0, len(subscriptions))
		for _, sub := range subscriptions {
			names = append(names, sub.Name)
			if _, err := tx.Exec(ctx, `
				INSERT INTO fleet_partner_event_consumers (name, base_url, enabled)
				VALUES ($1, $2, true)
				ON CONFLICT (name) DO UPDATE SET base_url = excluded.base_url, enabled = true, updated_at = now()`,
				sub.Name, sub.BaseURL); err != nil {
				return fmt.Errorf("events: sync consumer %s: %w", sub.Name, err)
			}
			if _, err := tx.Exec(ctx, `DELETE FROM fleet_partner_event_consumer_patterns WHERE consumer = $1`, sub.Name); err != nil {
				return err
			}
			for _, pattern := range sub.Patterns {
				if _, err := tx.Exec(ctx, `INSERT INTO fleet_partner_event_consumer_patterns (consumer, pattern)
					VALUES ($1, $2) ON CONFLICT DO NOTHING`, sub.Name, pattern); err != nil {
					return err
				}
			}
		}
		_, err := tx.Exec(ctx, `UPDATE fleet_partner_event_consumers SET enabled = false, updated_at = now()
			WHERE enabled AND NOT (name = ANY($1::text[]))`, names)
		return err
	})
}

// ActiveConsumers lists enabled, unpaused consumers.
func (r *DeliveryRepository) ActiveConsumers(ctx context.Context) ([]string, error) {
	rows, err := r.pool.Query(ctx, `SELECT name FROM fleet_partner_event_consumers
		WHERE enabled AND NOT paused ORDER BY name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			return nil, err
		}
		out = append(out, name)
	}
	return out, rows.Err()
}

// ClaimForConsumer leases up to limit due deliveries of one consumer. A
// delivery is only claimable when no earlier delivery (lower aggregate
// version, then lower id) of the same aggregate is still pending for that
// consumer, which gives per-aggregate ordering without serializing
// unrelated aggregates. A paused or disabled consumer yields nothing.
func (r *DeliveryRepository) ClaimForConsumer(ctx context.Context, consumer, owner string, lease time.Duration, limit, maxAttempts int) ([]Delivery, error) {
	if limit <= 0 {
		limit = 50
	}
	if maxAttempts <= 0 {
		maxAttempts = DefaultDeliveryMaxAttempts
	}
	rows, err := r.pool.Query(ctx, `
		UPDATE fleet_partner_event_deliveries d SET
			lease_owner = $2,
			lease_expires_at = now() + make_interval(secs => $3::double precision)
		FROM fleet_partner_outbox o
		WHERE o.id = d.event_id AND d.id IN (
			SELECT c.id FROM fleet_partner_event_deliveries c
			JOIN fleet_partner_event_consumers k ON k.name = c.consumer AND k.enabled AND NOT k.paused
			WHERE c.consumer = $1
			  AND c.status = 'PENDING'
			  AND c.available_at <= now()
			  AND (c.lease_expires_at IS NULL OR c.lease_expires_at < now())
			  AND c.attempts < $5
			  AND NOT EXISTS (
				SELECT 1 FROM fleet_partner_event_deliveries p
				WHERE p.consumer = c.consumer AND p.status = 'PENDING'
				  AND p.aggregate_type = c.aggregate_type AND p.aggregate_id = c.aggregate_id
				  AND (p.aggregate_version, p.id) < (c.aggregate_version, c.id)
			  )
			ORDER BY c.id
			LIMIT $4
			FOR UPDATE OF c SKIP LOCKED
		)
		RETURNING d.id, d.consumer, d.event_id, d.event_type, d.aggregate_type, d.aggregate_id,
			d.aggregate_version, COALESCE(d.organization_id, ''), d.status, d.attempts, d.available_at,
			d.last_status_code, d.last_error_redacted, d.backfill, d.created_at, d.delivered_at,
			d.dead_lettered_at, o.payload`,
		consumer, owner, lease.Seconds(), limit, maxAttempts)
	if err != nil {
		return nil, fmt.Errorf("events: claim deliveries: %w", err)
	}
	defer rows.Close()
	var out []Delivery
	for rows.Next() {
		var d Delivery
		if err := rows.Scan(&d.ID, &d.Consumer, &d.EventID, &d.EventType, &d.AggregateType, &d.AggregateID,
			&d.AggregateVersion, &d.OrganizationID, &d.Status, &d.Attempts, &d.AvailableAt,
			&d.LastStatusCode, &d.LastError, &d.Backfill, &d.CreatedAt, &d.DeliveredAt,
			&d.DeadLetteredAt, &d.StoredEnvelope); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// MarkDelivered finalizes an accepted delivery (lease owner only) and
// advances the consumer cursor.
func (r *DeliveryRepository) MarkDelivered(ctx context.Context, owner string, d Delivery, statusCode int) error {
	return database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `UPDATE fleet_partner_event_deliveries SET
				status = 'DELIVERED', delivered_at = now(), attempts = attempts + 1,
				last_status_code = $1, last_error_redacted = '', lease_owner = NULL, lease_expires_at = NULL
			WHERE id = $2 AND lease_owner = $3 AND status = 'PENDING'`, statusCode, d.ID, owner)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return fmt.Errorf("events: delivery %d is not leased by %s", d.ID, owner)
		}
		_, err = tx.Exec(ctx, `UPDATE fleet_partner_event_consumers SET
				last_delivered_event_id = $1, last_delivered_at = now(), updated_at = now()
			WHERE name = $2`, d.EventID, d.Consumer)
		return err
	})
}

// MarkFailed records a failed attempt (lease owner only). A permanent
// failure, or the last allowed attempt, dead-letters the delivery for this
// consumer only; otherwise it is rescheduled with capped exponential backoff.
func (r *DeliveryRepository) MarkFailed(ctx context.Context, owner string, d Delivery, statusCode int, cause error, permanent bool, maxAttempts int) error {
	if maxAttempts <= 0 {
		maxAttempts = DefaultDeliveryMaxAttempts
	}
	tag, err := r.pool.Exec(ctx, `UPDATE fleet_partner_event_deliveries SET
			attempts = attempts + 1,
			last_status_code = $1,
			last_error_redacted = $2,
			status = CASE WHEN $3 OR attempts + 1 >= $4 THEN 'DEAD_LETTERED' ELSE 'PENDING' END,
			dead_lettered_at = CASE WHEN $3 OR attempts + 1 >= $4 THEN now() ELSE NULL END,
			available_at = now() + make_interval(secs => LEAST(300, power(2, attempts + 1))),
			lease_owner = NULL, lease_expires_at = NULL
		WHERE id = $5 AND lease_owner = $6 AND status = 'PENDING'`,
		statusCode, redactError(cause), permanent, maxAttempts, d.ID, owner)
	if err != nil {
		return fmt.Errorf("events: mark delivery failed: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return fmt.Errorf("events: delivery %d is not leased by %s", d.ID, owner)
	}
	return nil
}

// RecoverExpiredLeases releases leases of crashed delivery workers in its
// own short statement (claiming never steals a live lease).
func (r *DeliveryRepository) RecoverExpiredLeases(ctx context.Context) (int64, error) {
	tag, err := r.pool.Exec(ctx, `UPDATE fleet_partner_event_deliveries SET lease_owner = NULL, lease_expires_at = NULL
		WHERE status = 'PENDING' AND lease_expires_at IS NOT NULL AND lease_expires_at < now()`)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

// SetConsumerPaused pauses or resumes one consumer with an audit row in the
// same transaction. Pausing stops claims; nothing is lost while paused.
func (r *DeliveryRepository) SetConsumerPaused(ctx context.Context, consumer string, paused bool, action OperatorAction) error {
	if err := action.validate(); err != nil {
		return err
	}
	return database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		var tag interface{ RowsAffected() int64 }
		var err error
		if paused {
			tag, err = tx.Exec(ctx, `UPDATE fleet_partner_event_consumers SET paused = true, paused_reason = $2,
				paused_by = $3, paused_at = now(), updated_at = now() WHERE name = $1`,
				consumer, strings.TrimSpace(action.Reason), action.OperatorService)
		} else {
			tag, err = tx.Exec(ctx, `UPDATE fleet_partner_event_consumers SET paused = false, paused_reason = '',
				paused_by = '', paused_at = NULL, updated_at = now() WHERE name = $1`, consumer)
		}
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return ErrConsumerNotFound
		}
		verb := "event_consumer.resumed"
		if paused {
			verb = "event_consumer.paused"
		}
		return RecordOperatorAudit(ctx, tx, action, verb, "event_consumer", consumer, nil)
	})
}

// ReplayDelivery returns one dead-lettered delivery to PENDING as a backfill.
func (r *DeliveryRepository) ReplayDelivery(ctx context.Context, deliveryID int64, action OperatorAction) error {
	if err := action.validate(); err != nil {
		return err
	}
	return database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		var consumer, eventID string
		err := tx.QueryRow(ctx, `UPDATE fleet_partner_event_deliveries SET status = 'PENDING', attempts = 0,
				available_at = now(), dead_lettered_at = NULL, last_error_redacted = '', backfill = true,
				lease_owner = NULL, lease_expires_at = NULL
			WHERE id = $1 AND status = 'DEAD_LETTERED' RETURNING consumer, event_id`, deliveryID).Scan(&consumer, &eventID)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrDeliveryNotFound
		}
		if err != nil {
			return err
		}
		return RecordOperatorAudit(ctx, tx, action, "event_delivery.replayed", "event_delivery",
			fmt.Sprint(deliveryID), map[string]any{"consumer": consumer, "eventId": eventID})
	})
}

// RangeReplay describes an operator backfill of committed events.
type RangeReplay struct {
	Consumer string
	From, To time.Time
	// EventTypes are Section 61 names or "family.*" patterns; empty means
	// the consumer's own allowlist.
	EventTypes     []string
	OrganizationID string
}

// ReplayRange queues committed outbox events whose commit time falls in
// [From, To) for one consumer as backfill deliveries: missing deliveries are
// created, existing ones are reset to PENDING. Only event types allowed for
// the consumer are queued. Returns how many deliveries were queued.
func (r *DeliveryRepository) ReplayRange(ctx context.Context, replay RangeReplay, action OperatorAction) (int64, error) {
	if err := action.validate(); err != nil {
		return 0, err
	}
	if replay.From.IsZero() || replay.To.IsZero() || !replay.From.Before(replay.To) {
		return 0, fmt.Errorf("events: replay range needs from < to")
	}
	patterns := make([]string, 0, len(replay.EventTypes))
	for _, p := range replay.EventTypes {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		patterns = append(patterns, NormalizeEventPattern(p))
	}
	var queued int64
	err := database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		var exists bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM fleet_partner_event_consumers WHERE name = $1)`, replay.Consumer).Scan(&exists); err != nil {
			return err
		}
		if !exists {
			return ErrConsumerNotFound
		}
		matches := func(alias string) string {
			return `(p.pattern = '*' OR p.pattern = ` + alias + `
				OR (right(p.pattern, 2) = '.*' AND left(` + alias + `, length(p.pattern) - 1) = left(p.pattern, length(p.pattern) - 1)))`
		}
		tag, err := tx.Exec(ctx, `
			WITH candidates AS (
				SELECT o.id, COALESCE(o.section61_event_type, o.event_type) AS wire, o.aggregate_type,
					o.aggregate_id, o.organization_id,
					COALESCE((o.payload->>'aggregateVersion')::bigint, 0) AS aggregate_version
				FROM fleet_partner_outbox o
				WHERE o.created_at >= $2 AND o.created_at < $3
				  AND ($5 = '' OR o.organization_id = $5)
				ORDER BY o.seq
				LIMIT $6
			)
			INSERT INTO fleet_partner_event_deliveries
				(consumer, event_id, event_type, aggregate_type, aggregate_id, aggregate_version, organization_id, backfill)
			SELECT $1, c.id, c.wire, c.aggregate_type, c.aggregate_id, c.aggregate_version, c.organization_id, true
			FROM candidates c
			WHERE EXISTS (SELECT 1 FROM fleet_partner_event_consumer_patterns p WHERE p.consumer = $1 AND `+matches("c.wire")+`)
			  AND (COALESCE(cardinality($4::text[]), 0) = 0 OR EXISTS (
				SELECT 1 FROM unnest($4::text[]) AS p(pattern) WHERE `+matches("c.wire")+`))
			ON CONFLICT (consumer, event_id) DO UPDATE SET status = 'PENDING', attempts = 0, available_at = now(),
				delivered_at = NULL, dead_lettered_at = NULL, last_error_redacted = '', backfill = true,
				lease_owner = NULL, lease_expires_at = NULL`,
			replay.Consumer, replay.From.UTC(), replay.To.UTC(), patterns, replay.OrganizationID, MaxReplayRange)
		if err != nil {
			return fmt.Errorf("events: replay range: %w", err)
		}
		queued = tag.RowsAffected()
		return RecordOperatorAudit(ctx, tx, action, "event_range.replayed", "event_consumer", replay.Consumer,
			map[string]any{"from": replay.From.UTC(), "to": replay.To.UTC(), "eventTypes": patterns,
				"organizationId": replay.OrganizationID, "queued": queued})
	})
	return queued, err
}

// ListDeadLettered lists one consumer's dead-lettered deliveries.
func (r *DeliveryRepository) ListDeadLettered(ctx context.Context, consumer string, limit int) ([]Delivery, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	rows, err := r.pool.Query(ctx, `SELECT id, consumer, event_id, event_type, aggregate_type, aggregate_id,
			aggregate_version, COALESCE(organization_id, ''), status, attempts, available_at, last_status_code,
			last_error_redacted, backfill, created_at, delivered_at, dead_lettered_at
		FROM fleet_partner_event_deliveries WHERE consumer = $1 AND status = 'DEAD_LETTERED'
		ORDER BY dead_lettered_at DESC, id DESC LIMIT $2`, consumer, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Delivery{}
	for rows.Next() {
		var d Delivery
		if err := rows.Scan(&d.ID, &d.Consumer, &d.EventID, &d.EventType, &d.AggregateType, &d.AggregateID,
			&d.AggregateVersion, &d.OrganizationID, &d.Status, &d.Attempts, &d.AvailableAt, &d.LastStatusCode,
			&d.LastError, &d.Backfill, &d.CreatedAt, &d.DeliveredAt, &d.DeadLetteredAt); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// ConsumerStatuses summarizes every consumer.
func (r *DeliveryRepository) ConsumerStatuses(ctx context.Context) ([]ConsumerStatus, error) {
	rows, err := r.pool.Query(ctx, `
		SELECT c.name, c.base_url, c.enabled, c.paused, c.paused_reason, c.paused_by, c.paused_at,
			COALESCE((SELECT array_agg(p.pattern ORDER BY p.pattern) FROM fleet_partner_event_consumer_patterns p WHERE p.consumer = c.name), '{}'),
			(SELECT count(*) FROM fleet_partner_event_deliveries d WHERE d.consumer = c.name AND d.status = 'PENDING'),
			(SELECT count(*) FROM fleet_partner_event_deliveries d WHERE d.consumer = c.name AND d.status = 'DEAD_LETTERED'),
			COALESCE(EXTRACT(EPOCH FROM now() - (SELECT min(d.created_at) FROM fleet_partner_event_deliveries d WHERE d.consumer = c.name AND d.status = 'PENDING')), 0),
			c.last_delivered_event_id, c.last_delivered_at
		FROM fleet_partner_event_consumers c ORDER BY c.name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []ConsumerStatus{}
	for rows.Next() {
		var s ConsumerStatus
		if err := rows.Scan(&s.Name, &s.BaseURL, &s.Enabled, &s.Paused, &s.PausedReason, &s.PausedBy, &s.PausedAt,
			&s.Patterns, &s.Pending, &s.DeadLettered, &s.OldestPendingSeconds, &s.LastDeliveredEventID,
			&s.LastDeliveredAt); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}
