package authrepositories

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// DriverAccount is a rider account as the driver account needs it: the
// sign-in identity, with the name and photo from the rider's profile when
// one exists (the profile is created during onboarding).
type DriverAccount struct {
	ID       string
	Phone    string
	Email    string
	FullName string
	PhotoURL string
	Status   string
}

// DriverAccounts is the rider account directory the combined driver-service
// reads to link one driver account to a dispatch rider account.
type DriverAccounts struct {
	db *pgxpool.Pool
}

func NewDriverAccounts(db *pgxpool.Pool) *DriverAccounts { return &DriverAccounts{db: db} }

const driverAccountSelect = `SELECT i.id::text, i.phone_number, COALESCE(i.email, p.email, ''),
	COALESCE(p.full_name, ''), COALESCE(p.profile_photo_url, ''), i.status
	FROM dispatch_rider_identities i LEFT JOIN providers p ON p.id = i.id`

// ByPhone returns the rider account holding a normalized phone number.
func (r *DriverAccounts) ByPhone(ctx context.Context, phone string) (DriverAccount, bool, error) {
	return r.one(ctx, driverAccountSelect+` WHERE i.phone_number = $1`, phone)
}

// ByEmail returns the rider account holding a lowercase email.
func (r *DriverAccounts) ByEmail(ctx context.Context, email string) (DriverAccount, bool, error) {
	return r.one(ctx, driverAccountSelect+` WHERE lower(i.email) = $1`, email)
}

// List pages through rider accounts in id order.
func (r *DriverAccounts) List(ctx context.Context, afterID string, limit int) ([]DriverAccount, error) {
	rows, err := r.db.Query(ctx, driverAccountSelect+`
		WHERE ($1 = '' OR i.id > $1::uuid) ORDER BY i.id LIMIT $2`, afterID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []DriverAccount
	for rows.Next() {
		a, err := scanDriverAccount(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// HasActiveJob reports whether the rider has an accepted delivery that is not
// finished.
func (r *DriverAccounts) HasActiveJob(ctx context.Context, riderID string) (bool, error) {
	var active bool
	err := r.db.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM trips
		WHERE provider_id = $1 AND status IN ('assigned','en_route_pickup','arrived_pickup','in_progress'))`,
		riderID).Scan(&active)
	return active, err
}

func (r *DriverAccounts) one(ctx context.Context, query, arg string) (DriverAccount, bool, error) {
	a, err := scanDriverAccount(r.db.QueryRow(ctx, query, arg))
	if errors.Is(err, pgx.ErrNoRows) {
		return DriverAccount{}, false, nil
	}
	if err != nil {
		return DriverAccount{}, false, err
	}
	return a, true, nil
}

func scanDriverAccount(row pgx.Row) (DriverAccount, error) {
	var a DriverAccount
	err := row.Scan(&a.ID, &a.Phone, &a.Email, &a.FullName, &a.PhotoURL, &a.Status)
	a.Email = strings.ToLower(a.Email)
	return a, err
}
