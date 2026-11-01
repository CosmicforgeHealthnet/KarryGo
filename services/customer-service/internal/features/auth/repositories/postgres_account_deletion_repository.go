package authrepositories

import (
	"context"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
)

// AccountDeletionEvent is the customer_auth_events type recorded when a
// customer deletes their own account.
const AccountDeletionEvent = "account_deleted"

type AccountDeletionRepository interface {
	// DeleteAccount deletes the customer's account and reports whether this
	// call performed the deletion (false when it was already deleted).
	DeleteAccount(ctx context.Context, customerID string) (bool, error)
}

type PostgresAccountDeletionRepository struct {
	db *pgxpool.Pool
}

func NewPostgresAccountDeletionRepository(db *pgxpool.Pool) *PostgresAccountDeletionRepository {
	return &PostgresAccountDeletionRepository{db: db}
}

// personalDataStatements remove rows that exist only to describe the customer.
// Movement history, journey shares and admin evidence are kept: they are
// keyed by id only and other authorities or audits depend on them.
var personalDataStatements = []string{
	`DELETE FROM saved_locations WHERE customer_id = $1`,
	`DELETE FROM emergency_contacts WHERE customer_id = $1`,
	`DELETE FROM customer_guest_travellers WHERE customer_id = $1`,
	`DELETE FROM customer_mobility_preferences WHERE customer_id = $1`,
	`DELETE FROM customer_quality_preferences WHERE customer_id = $1`,
	`UPDATE customer_auth_events SET phone = NULL, email = NULL, ip_address = '', user_agent = '' WHERE customer_id = $1`,
	`UPDATE journey_share_sessions
	 SET status = 'REVOKED', version = version + 1, updated_at = now()
	 WHERE customer_id = $1 AND status = 'ACTIVE'`,
	`WITH withdrawn AS (
		UPDATE customer_marketing_consents
		SET status = 'WITHDRAWN', withdrawn_at = now(), version = version + 1,
		    capture_source = 'CUSTOMER_APP', updated_at = now()
		WHERE customer_id = $1 AND status = 'OPTED_IN'
		RETURNING customer_id, channel, market, version
	)
	INSERT INTO customer_marketing_consent_history
		(customer_id, channel, prior_status, status, market, recorded_version, capture_source)
	SELECT customer_id, channel, 'OPTED_IN', 'WITHDRAWN', market, version, 'CUSTOMER_APP' FROM withdrawn`,
}

func (r *PostgresAccountDeletionRepository) DeleteAccount(ctx context.Context, customerID string) (bool, error) {
	deleted := false
	err := pgx.BeginFunc(ctx, r.db, func(tx pgx.Tx) error {
		// The guarded UPDATE row-locks the customer, serialising concurrent
		// deletions; only the first one does the work.
		tag, err := tx.Exec(ctx, `
			UPDATE customers
			SET status = $2, deleted_at = now(), updated_at = now(),
			    phone = NULL, email = NULL, first_name = NULL, last_name = NULL,
			    profile_photo_url = NULL, profile_photo_asset_id = NULL
			WHERE id = $1 AND deleted_at IS NULL
		`, customerID, profilemodels.StatusDeleted)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return nil
		}
		deleted = true

		if _, err := RevokeAllCustomerSessions(ctx, tx, customerID); err != nil {
			return err
		}
		for _, statement := range personalDataStatements {
			if _, err := tx.Exec(ctx, statement, customerID); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `
			INSERT INTO customer_auth_events (customer_id, event_type) VALUES ($1, $2)
		`, customerID, AccountDeletionEvent)
		return err
	})
	return deleted, err
}
