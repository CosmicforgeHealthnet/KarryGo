package repositories

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/pricing-service/internal/features/geography/models"
)

// CountryRow is a country with its creation time.
type CountryRow struct {
	Code      string    `json:"code"`
	Name      string    `json:"name"`
	Currency  string    `json:"currency"`
	CreatedAt time.Time `json:"created_at"`
}

// StateRow is a state.
type StateRow struct {
	ID          string    `json:"id"`
	CountryCode string    `json:"country_code"`
	Code        string    `json:"code"`
	Name        string    `json:"name"`
	CreatedAt   time.Time `json:"created_at"`
}

// MarketRow is a market with its zone count.
type MarketRow struct {
	ID          string    `json:"id"`
	CountryCode string    `json:"country_code"`
	StateID     string    `json:"state_id,omitempty"`
	Code        string    `json:"code"`
	Name        string    `json:"name"`
	Timezone    string    `json:"timezone"`
	Status      string    `json:"status"`
	Zones       int64     `json:"zones"`
	CreatedAt   time.Time `json:"created_at"`
}

// ZoneRow is a zone with its current shape version.
type ZoneRow struct {
	ID             string          `json:"id"`
	MarketID       string          `json:"market_id"`
	Code           string          `json:"code"`
	Name           string          `json:"name"`
	Status         string          `json:"status"`
	CurrentVersion *int64          `json:"current_version"`
	CurrentShape   json.RawMessage `json:"current_shape,omitempty"`
	CreatedAt      time.Time       `json:"created_at"`
}

// ZoneVersionRow is one immutable shape.
type ZoneVersionRow struct {
	ID        string          `json:"id"`
	ZoneID    string          `json:"zone_id"`
	VersionNo int64           `json:"version_no"`
	Shape     json.RawMessage `json:"shape"`
	ShapeHash string          `json:"shape_hash"`
	CreatedBy string          `json:"created_by"`
	CreatedAt time.Time       `json:"created_at"`
}

// MappingRow maps a consuming service's zone onto a pricing zone.
type MappingRow struct {
	ID              string    `json:"id"`
	ConsumerService string    `json:"consumer_service"`
	ConsumerZoneID  string    `json:"consumer_zone_id"`
	PricingZoneID   string    `json:"pricing_zone_id"`
	ValidFrom       time.Time `json:"valid_from"`
	CreatedBy       string    `json:"created_by"`
	CreatedAt       time.Time `json:"created_at"`
}

const adminListLimit = 200

func collect[T any](rows pgx.Rows, scan func(pgx.Rows) (T, error)) ([]T, error) {
	defer rows.Close()
	out := []T{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, item)
	}
	return out, rows.Err()
}

// ListCountries returns every pricing country.
func (s *Store) ListCountries(ctx context.Context) ([]CountryRow, error) {
	rows, err := s.db.Query(ctx, `SELECT code, name, currency, created_at FROM pricing_countries ORDER BY code LIMIT $1`, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list countries: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (CountryRow, error) {
		var c CountryRow
		return c, r.Scan(&c.Code, &c.Name, &c.Currency, &c.CreatedAt)
	})
}

// ListStates returns states, optionally of one country.
func (s *Store) ListStates(ctx context.Context, countryCode string) ([]StateRow, error) {
	rows, err := s.db.Query(ctx, `SELECT id, country_code, code, name, created_at FROM pricing_states
		WHERE ($1 = '' OR country_code = $1) ORDER BY country_code, code LIMIT $2`, countryCode, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list states: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (StateRow, error) {
		var st StateRow
		return st, r.Scan(&st.ID, &st.CountryCode, &st.Code, &st.Name, &st.CreatedAt)
	})
}

const marketRowColumns = `m.id, m.country_code, COALESCE(m.state_id, ''), m.code, m.name, m.timezone, m.status,
	(SELECT count(*) FROM pricing_zones z WHERE z.market_id = m.id), m.created_at`

func scanMarketRow(r pgx.Row) (MarketRow, error) {
	var m MarketRow
	return m, r.Scan(&m.ID, &m.CountryCode, &m.StateID, &m.Code, &m.Name, &m.Timezone, &m.Status, &m.Zones, &m.CreatedAt)
}

// ListMarkets returns markets; marketID narrows to one (a delegated caller).
func (s *Store) ListMarkets(ctx context.Context, marketID string) ([]MarketRow, error) {
	rows, err := s.db.Query(ctx, `SELECT `+marketRowColumns+` FROM pricing_markets m
		WHERE ($1 = '' OR m.id = $1) ORDER BY m.code LIMIT $2`, marketID, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list markets: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (MarketRow, error) { return scanMarketRow(r) })
}

// MarketByID returns one market.
func (s *Store) MarketByID(ctx context.Context, id string) (MarketRow, error) {
	m, err := scanMarketRow(s.db.QueryRow(ctx, `SELECT `+marketRowColumns+` FROM pricing_markets m WHERE m.id = $1`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return MarketRow{}, fmt.Errorf("%w: market %s", models.ErrNotFound, id)
	}
	return m, err
}

const zoneRowColumns = `z.id, z.market_id, z.code, z.name, z.status,
	(SELECT max(v.version_no)::bigint FROM pricing_zone_versions v WHERE v.zone_id = z.id),
	(SELECT v.shape FROM pricing_zone_versions v WHERE v.zone_id = z.id ORDER BY v.version_no DESC LIMIT 1),
	z.created_at`

func scanZoneRow(r pgx.Row) (ZoneRow, error) {
	var z ZoneRow
	var shape []byte
	err := r.Scan(&z.ID, &z.MarketID, &z.Code, &z.Name, &z.Status, &z.CurrentVersion, &shape, &z.CreatedAt)
	if len(shape) > 0 {
		z.CurrentShape = shape
	}
	return z, err
}

// ListZones returns a market's zones.
func (s *Store) ListZones(ctx context.Context, marketID string) ([]ZoneRow, error) {
	rows, err := s.db.Query(ctx, `SELECT `+zoneRowColumns+` FROM pricing_zones z WHERE z.market_id = $1 ORDER BY z.code LIMIT $2`, marketID, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list zones: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (ZoneRow, error) { return scanZoneRow(r) })
}

// ZoneByID returns one zone.
func (s *Store) ZoneByID(ctx context.Context, id string) (ZoneRow, error) {
	z, err := scanZoneRow(s.db.QueryRow(ctx, `SELECT `+zoneRowColumns+` FROM pricing_zones z WHERE z.id = $1`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return ZoneRow{}, fmt.Errorf("%w: zone %s", models.ErrNotFound, id)
	}
	return z, err
}

// ListZoneVersions returns a zone's shapes, newest first.
func (s *Store) ListZoneVersions(ctx context.Context, zoneID string) ([]ZoneVersionRow, error) {
	rows, err := s.db.Query(ctx, `SELECT id, zone_id, version_no, shape, shape_hash, created_by, created_at
		FROM pricing_zone_versions WHERE zone_id = $1 ORDER BY version_no DESC LIMIT $2`, zoneID, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list zone versions: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (ZoneVersionRow, error) {
		var v ZoneVersionRow
		var shape []byte
		err := r.Scan(&v.ID, &v.ZoneID, &v.VersionNo, &shape, &v.ShapeHash, &v.CreatedBy, &v.CreatedAt)
		v.Shape = shape
		return v, err
	})
}

// ListMappings returns the consumer-zone mappings onto a pricing zone.
func (s *Store) ListMappings(ctx context.Context, zoneID string) ([]MappingRow, error) {
	rows, err := s.db.Query(ctx, `SELECT id, consumer_service, consumer_zone_id, pricing_zone_id, valid_from, created_by, created_at
		FROM pricing_zone_mappings WHERE pricing_zone_id = $1 ORDER BY valid_from DESC LIMIT $2`, zoneID, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list mappings: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (MappingRow, error) {
		var m MappingRow
		return m, r.Scan(&m.ID, &m.ConsumerService, &m.ConsumerZoneID, &m.PricingZoneID, &m.ValidFrom, &m.CreatedBy, &m.CreatedAt)
	})
}

const changeColumns = `id, kind, market_id, COALESCE(zone_id, ''), payload, payload_hash, status, version, created_by, reason,
	COALESCE(approval_request_id, ''), COALESCE(result_ref, ''), COALESCE(applied_by, ''), applied_at, created_at, updated_at`

func scanChange(r pgx.Row) (models.Change, error) {
	var c models.Change
	var payload []byte
	err := r.Scan(&c.ID, &c.Kind, &c.MarketID, &c.ZoneID, &payload, &c.PayloadHash, &c.Status, &c.Version, &c.CreatedBy, &c.Reason,
		&c.ApprovalRequestID, &c.ResultRef, &c.AppliedBy, &c.AppliedAt, &c.CreatedAt, &c.UpdatedAt)
	c.Payload = payload
	return c, err
}

// InsertChange stores a new draft change.
func (s *Store) InsertChange(ctx context.Context, c models.Change) (models.Change, error) {
	var zone any
	if c.ZoneID != "" {
		zone = c.ZoneID
	}
	stored, err := scanChange(s.db.QueryRow(ctx, `INSERT INTO pricing_geography_changes (id, kind, market_id, zone_id, payload, payload_hash, created_by, reason)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING `+changeColumns,
		c.ID, c.Kind, c.MarketID, zone, []byte(c.Payload), c.PayloadHash, c.CreatedBy, c.Reason))
	if err != nil {
		return models.Change{}, fmt.Errorf("geography: insert change: %w", err)
	}
	return stored, nil
}

// GetChange returns one change; lock takes a row lock for a transition.
func (s *Store) GetChange(ctx context.Context, id string, lock bool) (models.Change, error) {
	query := `SELECT ` + changeColumns + ` FROM pricing_geography_changes WHERE id = $1`
	if lock {
		query += ` FOR UPDATE`
	}
	c, err := scanChange(s.db.QueryRow(ctx, query, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return models.Change{}, fmt.Errorf("%w: change %s", models.ErrNotFound, id)
	}
	return c, err
}

// ListChanges returns changes, newest first; marketID narrows to one market.
func (s *Store) ListChanges(ctx context.Context, marketID, status string) ([]models.Change, error) {
	rows, err := s.db.Query(ctx, `SELECT `+changeColumns+` FROM pricing_geography_changes
		WHERE ($1 = '' OR market_id = $1) AND ($2 = '' OR status = $2) ORDER BY created_at DESC, id DESC LIMIT $3`, marketID, status, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: list changes: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (models.Change, error) { return scanChange(r) })
}

// TransitionChange moves a change one step, guarded by status and version.
func (s *Store) TransitionChange(ctx context.Context, id, from, to string, expectedVersion int64, approvalRequestID, resultRef, appliedBy string) (models.Change, error) {
	c, err := scanChange(s.db.QueryRow(ctx, `UPDATE pricing_geography_changes SET
			status = $3, version = version + 1, updated_at = now(),
			approval_request_id = COALESCE(NULLIF($5, ''), approval_request_id),
			result_ref = COALESCE(NULLIF($6, ''), result_ref),
			applied_by = CASE WHEN $3 = 'APPLIED' THEN $7 ELSE applied_by END,
			applied_at = CASE WHEN $3 = 'APPLIED' THEN now() ELSE applied_at END
		WHERE id = $1 AND status = $2 AND version = $4 RETURNING `+changeColumns,
		id, from, to, expectedVersion, approvalRequestID, resultRef, appliedBy))
	if errors.Is(err, pgx.ErrNoRows) {
		return models.Change{}, fmt.Errorf("%w: %s", models.ErrStaleChange, id)
	}
	if err != nil {
		return models.Change{}, fmt.Errorf("geography: transition change: %w", err)
	}
	return c, nil
}

// RecordChangeEvent appends a lifecycle step.
func (s *Store) RecordChangeEvent(ctx context.Context, changeID string, e models.ChangeEvent) error {
	_, err := s.db.Exec(ctx, `INSERT INTO pricing_geography_change_events (change_id, action, from_status, to_status, performed_by, reason, hq_approval_id)
		VALUES ($1, $2, $3, $4, $5, $6, $7)`, changeID, e.Action, e.FromStatus, e.ToStatus, e.PerformedBy, e.Reason, e.HQApprovalID)
	if err != nil {
		return fmt.Errorf("geography: record change event: %w", err)
	}
	return nil
}

// ChangeEvents returns a change's lifecycle, oldest first.
func (s *Store) ChangeEvents(ctx context.Context, changeID string) ([]models.ChangeEvent, error) {
	rows, err := s.db.Query(ctx, `SELECT action, from_status, to_status, performed_by, reason, hq_approval_id, occurred_at
		FROM pricing_geography_change_events WHERE change_id = $1 ORDER BY occurred_at, id LIMIT $2`, changeID, adminListLimit)
	if err != nil {
		return nil, fmt.Errorf("geography: change events: %w", err)
	}
	return collect(rows, func(r pgx.Rows) (models.ChangeEvent, error) {
		var e models.ChangeEvent
		return e, r.Scan(&e.Action, &e.FromStatus, &e.ToStatus, &e.PerformedBy, &e.Reason, &e.HQApprovalID, &e.OccurredAt)
	})
}

// CreateZone inserts a new zone; an existing code in the market is refused.
func (s *Store) CreateZone(ctx context.Context, zone models.Zone) error {
	tag, err := s.db.Exec(ctx, `INSERT INTO pricing_zones (id, market_id, code, name) VALUES ($1, $2, $3, $4) ON CONFLICT (market_id, code) DO NOTHING`,
		zone.ID, zone.MarketID, zone.Code, zone.Name)
	if err != nil {
		return fmt.Errorf("geography: create zone: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("%w: zone code %s already exists in this market", models.ErrChangeState, zone.Code)
	}
	return nil
}

// SetZoneStatus switches a zone on or off.
func (s *Store) SetZoneStatus(ctx context.Context, zoneID, status string) error {
	tag, err := s.db.Exec(ctx, `UPDATE pricing_zones SET status = $2 WHERE id = $1 AND status <> $2`, zoneID, status)
	if err != nil {
		return fmt.Errorf("geography: set zone status: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("%w: zone %s is already %s", models.ErrChangeState, zoneID, status)
	}
	return nil
}

// InsertMapping records a new consumer-zone mapping; a duplicate is refused.
func (s *Store) InsertMapping(ctx context.Context, id, consumerService, consumerZoneID, pricingZoneID, createdBy string, validFrom time.Time) error {
	tag, err := s.db.Exec(ctx, `INSERT INTO pricing_zone_mappings (id, consumer_service, consumer_zone_id, pricing_zone_id, valid_from, created_by)
		VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (consumer_service, consumer_zone_id, valid_from) DO NOTHING`,
		id, consumerService, consumerZoneID, pricingZoneID, validFrom, createdBy)
	if err != nil {
		return fmt.Errorf("geography: insert mapping: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("%w: a mapping for this consumer zone already starts at that time", models.ErrChangeState)
	}
	return nil
}
