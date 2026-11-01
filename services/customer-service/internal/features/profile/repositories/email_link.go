package profilerepositories

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	"cosmicforge/logistics/shared/go/apperrors"
)

// EmailInUseMessage is the customer-facing message when another account
// already owns an email address.
const EmailInUseMessage = "That email address is already linked to another account."

// EmailOwnerID reports which customer, if any, owns an email address. A
// deleted account has its email cleared, so it never owns one.
func (r *PostgresCustomerRepository) EmailOwnerID(ctx context.Context, email string) (string, bool, error) {
	var id string
	err := r.db.QueryRow(ctx, `SELECT id::text FROM customers WHERE email = $1`, email).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return id, true, nil
}

// LinkEmail sets a verified email on the customer and records eventType in
// customer_auth_events in the same transaction. The unique index on
// customers.email is the final guard against two accounts claiming one
// address at once.
func (r *PostgresCustomerRepository) LinkEmail(ctx context.Context, customerID, email, eventType, ipAddress, userAgent string) (profilemodels.Customer, error) {
	var customer profilemodels.Customer
	err := pgx.BeginFunc(ctx, r.db, func(tx pgx.Tx) error {
		row := tx.QueryRow(ctx, `
			UPDATE customers
			SET email = $2, updated_at = now()
			WHERE id = $1 AND deleted_at IS NULL
			RETURNING id::text, COALESCE(phone, ''), COALESCE(email, ''), first_name, last_name, onboarding_status, status, profile_photo_url, profile_photo_asset_id, created_at, updated_at
		`, customerID, email)
		var err error
		customer, err = scanCustomer(row)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `
			INSERT INTO customer_auth_events (customer_id, phone, email, event_type, ip_address, user_agent)
			VALUES ($1, NULLIF($2, ''), $3, $4, $5, $6)
		`, customer.ID, customer.Phone, email, eventType, ipAddress, userAgent)
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return profilemodels.Customer{}, apperrors.NotFound("Customer could not be found.", err)
	}
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return profilemodels.Customer{}, apperrors.Conflict(EmailInUseMessage, err)
	}
	return customer, err
}
