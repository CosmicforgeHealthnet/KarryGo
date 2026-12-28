// Package repositories stores the driver account in its own schema.
package repositories

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/models"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// Querier is satisfied by both the pool and a transaction.
type Querier interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

type Postgres struct {
	db *pgxpool.Pool
}

func NewPostgres(db *pgxpool.Pool) *Postgres { return &Postgres{db: db} }

// DB is the pool, for callers that open their own transactions.
func (p *Postgres) DB() *pgxpool.Pool { return p.db }

// IsUniqueViolation reports a unique-constraint failure, and which one.
func IsUniqueViolation(err error) (string, bool) {
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return pgErr.ConstraintName, true
	}
	return "", false
}

// ─── Drivers ────────────────────────────────────────────────────────────────

const driverColumns = `id, phone, email, first_name, last_name, photo_url, status, created_at, updated_at`

func scanDriver(row pgx.Row) (models.Driver, error) {
	var d models.Driver
	err := row.Scan(&d.ID, &d.Phone, &d.Email, &d.FirstName, &d.LastName, &d.PhotoURL, &d.Status, &d.CreatedAt, &d.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return models.Driver{}, models.ErrNotFound
	}
	return d, err
}

func (p *Postgres) DriverByID(ctx context.Context, q Querier, id string) (models.Driver, error) {
	return scanDriver(q.QueryRow(ctx, `SELECT `+driverColumns+` FROM drivers WHERE id = $1`, id))
}

// DriverByIdentifier finds the driver holding a phone number or email.
func (p *Postgres) DriverByIdentifier(ctx context.Context, q Querier, id models.Identifier) (models.Driver, error) {
	column := "phone"
	if id.Type == "email" {
		column = "email"
	}
	return scanDriver(q.QueryRow(ctx, `SELECT `+driverColumns+` FROM drivers WHERE `+column+` = $1`, id.Value))
}

// CreateDriver inserts a driver for an identifier, or returns the one that
// already holds it (two first sign-ins racing end with one driver).
func (p *Postgres) CreateDriver(ctx context.Context, q Querier, id models.Identifier) (models.Driver, error) {
	var phone, email *string
	if id.Type == "email" {
		email = &id.Value
	} else {
		phone = &id.Value
	}
	d, err := scanDriver(q.QueryRow(ctx, `
		INSERT INTO drivers (phone, email) VALUES ($1, $2)
		ON CONFLICT DO NOTHING
		RETURNING `+driverColumns, phone, email))
	if errors.Is(err, models.ErrNotFound) {
		return p.DriverByIdentifier(ctx, q, id)
	}
	return d, err
}

// FillProfile sets name and photo only where the driver has none yet.
func (p *Postgres) FillProfile(ctx context.Context, q Querier, id, firstName, lastName, photoURL string) error {
	_, err := q.Exec(ctx, `
		UPDATE drivers SET
			first_name = CASE WHEN first_name = '' THEN $2 ELSE first_name END,
			last_name  = CASE WHEN last_name  = '' THEN $3 ELSE last_name  END,
			photo_url  = CASE WHEN photo_url  = '' THEN $4 ELSE photo_url  END,
			updated_at = now()
		WHERE id = $1 AND (first_name = '' OR last_name = '' OR photo_url = '')`,
		id, firstName, lastName, photoURL)
	return err
}

// ─── Sign-in codes ──────────────────────────────────────────────────────────

func (p *Postgres) CountRecentChallenges(ctx context.Context, id models.Identifier, since time.Time) (int, error) {
	var n int
	err := p.db.QueryRow(ctx, `SELECT count(*) FROM driver_otp_challenges WHERE identifier_type = $1 AND identifier = $2 AND created_at >= $3`, id.Type, id.Value, since).Scan(&n)
	return n, err
}

func (p *Postgres) SaveChallenge(ctx context.Context, c models.OTPChallenge) error {
	_, err := p.db.Exec(ctx, `
		INSERT INTO driver_otp_challenges (id, identifier_type, identifier, otp_hash, expires_at)
		VALUES ($1, $2, $3, $4, $5)`, c.ID, c.IdentifierType, c.Identifier, c.OTPHash, c.ExpiresAt)
	return err
}

func (p *Postgres) ChallengeByID(ctx context.Context, id string) (models.OTPChallenge, error) {
	var c models.OTPChallenge
	err := p.db.QueryRow(ctx, `
		SELECT id, identifier_type, identifier, otp_hash, attempts, expires_at, consumed_at
		FROM driver_otp_challenges WHERE id = $1`, id).
		Scan(&c.ID, &c.IdentifierType, &c.Identifier, &c.OTPHash, &c.Attempts, &c.ExpiresAt, &c.ConsumedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, models.ErrNotFound
	}
	return c, err
}

func (p *Postgres) RecordFailedAttempt(ctx context.Context, id string) error {
	_, err := p.db.Exec(ctx, `UPDATE driver_otp_challenges SET attempts = attempts + 1 WHERE id = $1`, id)
	return err
}

// ConsumeChallenge marks a code used. Only one caller can win: a code that
// was already used, or is out of attempts, is refused.
func (p *Postgres) ConsumeChallenge(ctx context.Context, id string, maxAttempts int) (bool, error) {
	tag, err := p.db.Exec(ctx, `
		UPDATE driver_otp_challenges SET consumed_at = now()
		WHERE id = $1 AND consumed_at IS NULL AND attempts < $2 AND expires_at > now()`, id, maxAttempts)
	return tag.RowsAffected() == 1, err
}

// ─── Sessions ───────────────────────────────────────────────────────────────

func (p *Postgres) CreateSession(ctx context.Context, q Querier, s models.Session) error {
	_, err := q.Exec(ctx, `
		INSERT INTO driver_sessions (id, driver_id, refresh_token_hash, device_id, user_agent, ip_address, expires_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		s.ID, s.DriverID, s.RefreshTokenHash, s.DeviceID, s.UserAgent, s.IPAddress, s.ExpiresAt)
	return err
}

// SessionForUpdate reads a session and locks it for the rest of the
// transaction, so a refresh token can only be rotated once.
func (p *Postgres) SessionForUpdate(ctx context.Context, q Querier, id string) (models.Session, error) {
	var s models.Session
	err := q.QueryRow(ctx, `
		SELECT id, driver_id, refresh_token_hash, device_id, user_agent, ip_address, expires_at, revoked_at
		FROM driver_sessions WHERE id = $1 FOR UPDATE`, id).
		Scan(&s.ID, &s.DriverID, &s.RefreshTokenHash, &s.DeviceID, &s.UserAgent, &s.IPAddress, &s.ExpiresAt, &s.RevokedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return s, models.ErrNotFound
	}
	return s, err
}

func (p *Postgres) RevokeSession(ctx context.Context, q Querier, id string) error {
	_, err := q.Exec(ctx, `UPDATE driver_sessions SET revoked_at = now() WHERE id = $1 AND revoked_at IS NULL`, id)
	return err
}

// SessionLive reports whether a session is unrevoked, unexpired and belongs
// to an active driver.
func (p *Postgres) SessionLive(ctx context.Context, sessionID, driverID string) (bool, error) {
	var live bool
	err := p.db.QueryRow(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM driver_sessions s JOIN drivers d ON d.id = s.driver_id
			WHERE s.id = $1 AND s.driver_id = $2 AND s.revoked_at IS NULL
			  AND s.expires_at > now() AND d.status = 'active')`, sessionID, driverID).Scan(&live)
	return live, err
}

// ─── Links ──────────────────────────────────────────────────────────────────

func (p *Postgres) Enrollments(ctx context.Context, driverID string) ([]models.Enrollment, error) {
	rows, err := p.db.Query(ctx, `
		SELECT driver_id, service_line, mode_provider_id, linked_by, linked_at
		FROM driver_enrollments WHERE driver_id = $1 ORDER BY linked_at`, driverID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []models.Enrollment
	for rows.Next() {
		var e models.Enrollment
		var line string
		if err := rows.Scan(&e.DriverID, &line, &e.ModeProviderID, &e.LinkedBy, &e.LinkedAt); err != nil {
			return nil, err
		}
		e.ServiceLine = driverlink.Line(line)
		out = append(out, e)
	}
	return out, rows.Err()
}

func (p *Postgres) EnrollmentFor(ctx context.Context, q Querier, driverID string, line driverlink.Line) (models.Enrollment, error) {
	var e models.Enrollment
	var l string
	err := q.QueryRow(ctx, `
		SELECT driver_id, service_line, mode_provider_id, linked_by, linked_at
		FROM driver_enrollments WHERE driver_id = $1 AND service_line = $2`, driverID, string(line)).
		Scan(&e.DriverID, &l, &e.ModeProviderID, &e.LinkedBy, &e.LinkedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return e, models.ErrNotFound
	}
	e.ServiceLine = driverlink.Line(l)
	return e, err
}

// DriverForAccount returns the driver a mode account is linked to.
func (p *Postgres) DriverForAccount(ctx context.Context, q Querier, line driverlink.Line, providerID string) (string, error) {
	var driverID string
	err := q.QueryRow(ctx, `SELECT driver_id FROM driver_enrollments WHERE service_line = $1 AND mode_provider_id = $2`, string(line), providerID).Scan(&driverID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", models.ErrNotFound
	}
	return driverID, err
}

func (p *Postgres) InsertEnrollment(ctx context.Context, q Querier, e models.Enrollment) (models.Enrollment, error) {
	var line string
	err := q.QueryRow(ctx, `
		INSERT INTO driver_enrollments (driver_id, service_line, mode_provider_id, linked_by)
		VALUES ($1, $2, $3, $4)
		RETURNING driver_id, service_line, mode_provider_id, linked_by, linked_at`,
		e.DriverID, string(e.ServiceLine), e.ModeProviderID, e.LinkedBy).
		Scan(&e.DriverID, &line, &e.ModeProviderID, &e.LinkedBy, &e.LinkedAt)
	e.ServiceLine = driverlink.Line(line)
	return e, err
}

// RecordConflict notes a link that could not be made, once per kind.
func (p *Postgres) RecordConflict(ctx context.Context, driverID string, line driverlink.Line, providerID, heldBy, reason, source string) error {
	var held *string
	if heldBy != "" {
		held = &heldBy
	}
	_, err := p.db.Exec(ctx, `
		INSERT INTO driver_link_conflicts (driver_id, service_line, mode_provider_id, held_by_driver_id, reason, source)
		VALUES ($1, $2, $3, $4, $5, $6)
		ON CONFLICT ON CONSTRAINT driver_link_conflicts_once DO NOTHING`,
		driverID, string(line), providerID, held, reason, source)
	return err
}
