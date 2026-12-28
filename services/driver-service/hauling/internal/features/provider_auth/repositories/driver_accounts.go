package providerauthrepositories

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
)

// DriverAccounts is the hauling account directory the combined driver-service
// reads to link one driver account to a hauling account.
type DriverAccounts struct {
	db *pgxpool.Pool
}

func NewDriverAccounts(db *pgxpool.Pool) *DriverAccounts { return &DriverAccounts{db: db} }

// ByPhone returns the hauling account holding a normalized phone number.
func (r *DriverAccounts) ByPhone(ctx context.Context, phone string) (providerauthmodels.Provider, bool, error) {
	return r.one(ctx, `SELECT `+providerColumns+` FROM truck_providers WHERE phone = $1`, phone)
}

// ByEmail returns the hauling account holding a lowercase email.
func (r *DriverAccounts) ByEmail(ctx context.Context, email string) (providerauthmodels.Provider, bool, error) {
	return r.one(ctx, `SELECT `+providerColumns+` FROM truck_providers WHERE lower(email) = $1`, email)
}

// List pages through hauling accounts in id order.
func (r *DriverAccounts) List(ctx context.Context, afterID string, limit int) ([]providerauthmodels.Provider, error) {
	rows, err := r.db.Query(ctx, `SELECT `+providerColumns+` FROM truck_providers
		WHERE ($1 = '' OR id > $1::uuid) ORDER BY id LIMIT $2`, afterID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []providerauthmodels.Provider
	for rows.Next() {
		p, err := scanProvider(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// HasActiveJob reports whether the driver has accepted a haul that is not
// delivered yet.
func (r *DriverAccounts) HasActiveJob(ctx context.Context, providerID string) (bool, error) {
	var active bool
	err := r.db.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM haulage_bookings
		WHERE provider_id = $1 AND status IN ('accepted','en_route_pickup','arrived_at_pickup',
			'picked_up','en_route_delivery'))`, providerID).Scan(&active)
	return active, err
}

func (r *DriverAccounts) one(ctx context.Context, query, arg string) (providerauthmodels.Provider, bool, error) {
	p, err := scanProvider(r.db.QueryRow(ctx, query, arg))
	if errors.Is(err, pgx.ErrNoRows) {
		return providerauthmodels.Provider{}, false, nil
	}
	if err != nil {
		return providerauthmodels.Provider{}, false, err
	}
	return p, true, nil
}
