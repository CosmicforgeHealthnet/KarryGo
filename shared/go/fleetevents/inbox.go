package fleetevents

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Querier is the subset of pgx used here; *pgxpool.Pool and pgx.Tx satisfy it.
type Querier interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

// Inbox records processed Fleet events in a service-owned table. Each
// service creates the table in its own migration with exactly this shape
// (the name is the service's choice):
//
//	CREATE TABLE <table> (
//	    event_id          text PRIMARY KEY,
//	    event_type        text NOT NULL,
//	    schema_version    int  NOT NULL CHECK (schema_version > 0),
//	    organization_id   text NOT NULL DEFAULT '',
//	    aggregate_type    text NOT NULL,
//	    aggregate_id      text NOT NULL,
//	    aggregate_version bigint NOT NULL CHECK (aggregate_version > 0),
//	    data_hash         text NOT NULL,
//	    outcome           text NOT NULL,
//	    backfill          boolean NOT NULL DEFAULT false,
//	    occurred_at       timestamptz NOT NULL,
//	    received_at       timestamptz NOT NULL DEFAULT now(),
//	    envelope          jsonb NOT NULL
//	);
//	CREATE INDEX <table>_aggregate_idx ON <table> (aggregate_type, aggregate_id, aggregate_version);
//
// The stored envelope is the audit copy: an operator can see exactly what
// Fleet said and what this service decided (outcome) without Fleet's help.
type Inbox struct {
	db     Querier
	table  string
	redact func(Envelope) Envelope
}

// WithRedaction makes Record store redact(env) instead of the delivered
// envelope, for receivers that must not keep personal or restricted data.
func (i *Inbox) WithRedaction(redact func(Envelope) Envelope) *Inbox {
	i.redact = redact
	return i
}

// RedactSensitive drops data for events classified confidential or
// restricted, or retained as personal data. Identity, type, aggregate,
// actor type and metadata are kept, which is what audit counts and analytics
// need; the payload of a sensitive event is not.
func RedactSensitive(env Envelope) Envelope {
	switch strings.ToLower(env.Metadata.Classification) {
	case "confidential", "restricted":
		env.Data = json.RawMessage(`{}`)
	}
	if strings.EqualFold(env.Metadata.RetentionClass, "personal") {
		env.Data = json.RawMessage(`{}`)
	}
	env.Actor.ID = ""
	return env
}

var tablePattern = regexp.MustCompile(`^[a-z_][a-z0-9_]{0,62}$`)

// NewInbox binds an inbox to a table. The name is validated because it is
// interpolated into SQL.
func NewInbox(db Querier, table string) (*Inbox, error) {
	if db == nil {
		return nil, errors.New("fleetevents: inbox needs a database")
	}
	if !tablePattern.MatchString(table) {
		return nil, fmt.Errorf("fleetevents: invalid inbox table %q", table)
	}
	return &Inbox{db: db, table: table}, nil
}

// Table reports the bound table.
func (i *Inbox) Table() string { return i.table }

// Seen reports whether eventID was already recorded, and with what outcome.
func (i *Inbox) Seen(ctx context.Context, eventID string) (bool, string, error) {
	var outcome string
	err := i.db.QueryRow(ctx, fmt.Sprintf(`SELECT outcome FROM %s WHERE event_id = $1`, i.table), eventID).Scan(&outcome)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, "", nil
	}
	if err != nil {
		return false, "", fmt.Errorf("fleetevents: inbox lookup: %w", err)
	}
	return true, outcome, nil
}

// Record stores a processed event. A concurrent first delivery that already
// recorded it wins; recording twice is not an error. q may be a transaction
// so a processor can commit its effect and the inbox row together.
func (i *Inbox) Record(ctx context.Context, q Querier, env Envelope, outcome string) (bool, error) {
	if q == nil {
		q = i.db
	}
	stored := env
	if i.redact != nil {
		stored = i.redact(env)
	}
	full, err := json.Marshal(stored)
	if err != nil {
		return false, fmt.Errorf("fleetevents: marshal envelope: %w", err)
	}
	tag, err := q.Exec(ctx, fmt.Sprintf(`
		INSERT INTO %s (event_id, event_type, schema_version, organization_id, aggregate_type,
			aggregate_id, aggregate_version, data_hash, outcome, backfill, occurred_at, envelope)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)
		ON CONFLICT (event_id) DO NOTHING`, i.table),
		env.EventID, env.Name(), env.SchemaVersion, env.OrganizationID, env.Aggregate.Type,
		env.Aggregate.ID, env.Aggregate.Version, Hash(stored.Data), outcome, env.Metadata.Backfill,
		env.OccurredAt.UTC(), full)
	if err != nil {
		return false, fmt.Errorf("fleetevents: inbox record: %w", err)
	}
	return tag.RowsAffected() == 1, nil
}
