package repositories

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/sealedcolumns"
)

// ---- Invitations ----

const invitationColumns = `id, organization_id, membership_id, provider_service, legal_name,
	email_normalized, phone_e164, existing_provider_id, invitation_token_hash, status, expires_at,
	delivery_status, notification_reference, attempts, created_by, accepted_at, declined_at,
	consumed_at, last_sent_at, resend_count, version, created_at, updated_at`

// CreateInvitation inserts a provider association invitation.
func (r *Repository) CreateInvitation(ctx context.Context, q database.Querier, organizationID string, invitation *models.Invitation) error {
	if invitation.ID == "" {
		invitation.ID = ids.New("pinv")
	}
	invitation.OrganizationID = organizationID
	invitation.Status = models.InvitationPending
	invitation.Version = 1
	sealedEmail, err := fieldcrypto.SealText(ctx, sealedcolumns.ProviderInvitationEmail, invitation.EmailNormalized)
	if err != nil {
		return fmt.Errorf("providers: seal invitation email: %w", err)
	}
	sealedPhone, err := fieldcrypto.SealText(ctx, sealedcolumns.ProviderInvitationPhone, invitation.PhoneE164)
	if err != nil {
		return fmt.Errorf("providers: seal invitation phone: %w", err)
	}
	_, err = q.Exec(ctx, `
		INSERT INTO fleet_partner_provider_invitations
			(id, organization_id, membership_id, provider_service, legal_name, email_normalized,
			 phone_e164, existing_provider_id, invitation_token_hash, status, expires_at,
			 delivery_status, attempts, created_by, version, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'PENDING', $10, 'PENDING', 0, $11, 1, now(), now())`,
		invitation.ID, organizationID, invitation.MembershipID, invitation.ProviderService,
		invitation.LegalName, sealedEmail, sealedPhone,
		invitation.ExistingProviderID, invitation.InvitationTokenHash, invitation.ExpiresAt,
		invitation.CreatedBy)
	if err != nil {
		return fmt.Errorf("providers: create invitation: %w", err)
	}
	return nil
}

// GetInvitationByMembership returns the pending invitation of a membership.
func (r *Repository) GetInvitationByMembership(ctx context.Context, organizationID string, membershipID string) (*models.Invitation, error) {
	row := r.db.QueryRow(ctx, `SELECT `+invitationColumns+`
		FROM fleet_partner_provider_invitations
		WHERE organization_id = $1 AND membership_id = $2
		ORDER BY created_at DESC LIMIT 1`, organizationID, membershipID)
	return scanInvitation(ctx, row)
}

// CancelInvitation retires an unsent reconciliation anchor before the real
// provider-consent invitation is created. It is compare-and-set so a provider
// outcome that already consumed the invitation can never be overwritten.
func (r *Repository) CancelInvitation(ctx context.Context, q database.Querier, invitationID string) error {
	_, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			status = 'CANCELLED', consumed_at = now(), version = version + 1, updated_at = now()
		WHERE id = $1 AND status = 'PENDING'`, invitationID)
	if err != nil {
		return fmt.Errorf("providers: cancel invitation: %w", err)
	}
	return nil
}

// SetInvitationOutcome records provider acceptance or decline.
//
// The organization can never call this on the provider's behalf: it is
// driven by events and internal callbacks from the owning provider service.
func (r *Repository) SetInvitationOutcome(ctx context.Context, q database.Querier, invitationID string, status string) error {
	tag, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			status = $2,
			accepted_at = CASE WHEN $2 = 'ACCEPTED' THEN now() ELSE accepted_at END,
			declined_at = CASE WHEN $2 = 'DECLINED' THEN now() ELSE declined_at END,
			consumed_at = now(), version = version + 1, updated_at = now()
		WHERE id = $1 AND status = 'PENDING'`, invitationID, status)
	if err != nil {
		return fmt.Errorf("providers: set invitation outcome: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrInvitationNotUsable
	}
	return nil
}

// ErrInvitationNotUsable means the invitation was already resolved.
var ErrInvitationNotUsable = errors.New("providers: invitation is not usable")

// RecordInvitationDelivery stores the invitation email delivery outcome. An
// accepted hand-off to notification-service also stamps last_sent_at, which
// is the anchor of the resend cooldown (FLEET-10.8).
func (r *Repository) RecordInvitationDelivery(ctx context.Context, invitationID string, status string, reference string) error {
	var ref *string
	if reference != "" {
		ref = &reference
	}
	_, err := r.db.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			delivery_status = $2, notification_reference = COALESCE($3, notification_reference),
			attempts = attempts + 1,
			last_sent_at = CASE WHEN $2 = 'ACCEPTED' THEN now() ELSE last_sent_at END,
			updated_at = now()
		WHERE id = $1`, invitationID, status, ref)
	if err != nil {
		return fmt.Errorf("providers: record invitation delivery: %w", err)
	}
	return nil
}

// LockLatestInvitation loads, and row-locks for the rest of tx, the newest
// invitation of a membership. The lock serialises concurrent resend requests
// so the cooldown and resend cap are checked against committed state.
func (r *Repository) LockLatestInvitation(ctx context.Context, tx pgx.Tx, organizationID string, membershipID string) (*models.Invitation, error) {
	row := tx.QueryRow(ctx, `SELECT `+invitationColumns+`
		FROM fleet_partner_provider_invitations
		WHERE organization_id = $1 AND membership_id = $2
		ORDER BY created_at DESC, id DESC LIMIT 1
		FOR UPDATE`, organizationID, membershipID)
	return scanInvitation(ctx, row)
}

// ExpireInvitation marks one lapsed PENDING invitation expired (the worker
// does the same in bulk); a resolved invitation is left untouched.
func (r *Repository) ExpireInvitation(ctx context.Context, tx pgx.Tx, invitationID string) error {
	_, err := tx.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET status = 'EXPIRED',
			version = version + 1, updated_at = now()
		WHERE id = $1 AND status = 'PENDING'`, invitationID)
	if err != nil {
		return fmt.Errorf("providers: expire invitation: %w", err)
	}
	return nil
}

// ClaimInvitationResend records an organization-requested resend on an
// invitation. When tokenHash is non-empty the invitation is still PENDING and
// its single-use token is rotated (the previous link stops working) with a
// fresh expiry; otherwise only the resend state moves. Compare-and-set on
// version so a concurrent provider decision is never overwritten.
func (r *Repository) ClaimInvitationResend(ctx context.Context, tx pgx.Tx, invitationID string, expectedVersion int64, tokenHash string, expiresAt *time.Time) error {
	tag, err := tx.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			invitation_token_hash = CASE WHEN $3 <> '' THEN $3 ELSE invitation_token_hash END,
			expires_at = COALESCE($4, expires_at),
			delivery_status = 'PENDING',
			last_sent_at = now(), resend_count = resend_count + 1,
			version = version + 1, updated_at = now()
		WHERE id = $1 AND version = $2
		  AND ($3 = '' OR status = 'PENDING')`, invitationID, expectedVersion, tokenHash, expiresAt)
	if err != nil {
		return fmt.Errorf("providers: claim invitation resend: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrInvitationNotUsable
	}
	return nil
}

// ReleaseInvitationResend undoes the rate-limit part of a resend claim whose
// notice could not be handed to notification-service, so the organization can
// retry without waiting out a cooldown for a message that was never sent.
func (r *Repository) ReleaseInvitationResend(ctx context.Context, tx pgx.Tx, invitationID string, previousLastSentAt *time.Time) error {
	_, err := tx.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			last_sent_at = $2, resend_count = GREATEST(resend_count - 1, 0),
			delivery_status = 'UNAVAILABLE', attempts = attempts + 1,
			version = version + 1, updated_at = now()
		WHERE id = $1`, invitationID, previousLastSentAt)
	if err != nil {
		return fmt.Errorf("providers: release invitation resend: %w", err)
	}
	return nil
}

// ConfirmInvitationResend stores the accepted notification reference of a
// resend.
func (r *Repository) ConfirmInvitationResend(ctx context.Context, tx pgx.Tx, invitationID string, reference string) error {
	_, err := tx.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET
			delivery_status = 'ACCEPTED', notification_reference = COALESCE(NULLIF($2, ''), notification_reference),
			attempts = attempts + 1, updated_at = now()
		WHERE id = $1`, invitationID, reference)
	if err != nil {
		return fmt.Errorf("providers: confirm invitation resend: %w", err)
	}
	return nil
}

// ExpireDueInvitations marks overdue invitations expired; used by the worker.
func (r *Repository) ExpireDueInvitations(ctx context.Context, limit int) (int64, error) {
	tag, err := r.db.Exec(ctx, `
		UPDATE fleet_partner_provider_invitations SET status = 'EXPIRED', updated_at = now()
		WHERE id IN (
			SELECT id FROM fleet_partner_provider_invitations
			WHERE status = 'PENDING' AND expires_at < now() LIMIT $1
		)`, limit)
	if err != nil {
		return 0, fmt.Errorf("providers: expire invitations: %w", err)
	}
	return tag.RowsAffected(), nil
}

func scanInvitation(ctx context.Context, row pgx.Row) (*models.Invitation, error) {
	var invitation models.Invitation
	err := row.Scan(&invitation.ID, &invitation.OrganizationID, &invitation.MembershipID,
		&invitation.ProviderService, &invitation.LegalName, &invitation.EmailNormalized,
		&invitation.PhoneE164, &invitation.ExistingProviderID, &invitation.InvitationTokenHash,
		&invitation.Status, &invitation.ExpiresAt, &invitation.DeliveryStatus,
		&invitation.NotificationReference, &invitation.Attempts, &invitation.CreatedBy,
		&invitation.AcceptedAt, &invitation.DeclinedAt, &invitation.ConsumedAt,
		&invitation.LastSentAt, &invitation.ResendCount, &invitation.Version, &invitation.CreatedAt, &invitation.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("providers: scan invitation: %w", err)
	}
	if err := fieldcrypto.OpenTextInto(ctx, map[string]*string{sealedcolumns.ProviderInvitationEmail: &invitation.EmailNormalized,
		sealedcolumns.ProviderInvitationPhone: &invitation.PhoneE164}); err != nil {
		return nil, fmt.Errorf("providers: open invitation: %w", err)
	}
	return &invitation, nil
}

// ---- Provisioning sagas ----

const sagaColumns = `id, organization_id, membership_id, provider_service, provider_resolution_status,
	provider_identity_status, association_status, subwallet_status, notification_status,
	overall_status, idempotency_key, attempts, last_error_code, next_attempt_at, version,
	created_at, updated_at, COALESCE(association_id, ''), association_source_version`

// CreateSaga inserts a provisioning saga for a membership.
func (r *Repository) CreateSaga(ctx context.Context, q database.Querier, organizationID string, saga *models.ProvisioningSaga) error {
	if saga.ID == "" {
		saga.ID = ids.New("psag")
	}
	saga.OrganizationID = organizationID
	saga.Version = 1
	_, err := q.Exec(ctx, `
		INSERT INTO fleet_partner_provider_provisioning_sagas
			(id, organization_id, membership_id, provider_service, idempotency_key, version, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, 1, now(), now())
		ON CONFLICT (membership_id) DO NOTHING`,
		saga.ID, organizationID, saga.MembershipID, saga.ProviderService, saga.IdempotencyKey)
	if err != nil {
		return fmt.Errorf("providers: create saga: %w", err)
	}
	return nil
}

// GetSaga loads the saga of a membership.
func (r *Repository) GetSaga(ctx context.Context, organizationID string, membershipID string) (*models.ProvisioningSaga, error) {
	row := r.db.QueryRow(ctx, `SELECT `+sagaColumns+`
		FROM fleet_partner_provider_provisioning_sagas
		WHERE organization_id = $1 AND membership_id = $2`, organizationID, membershipID)
	return scanSaga(row)
}

// UpdateSagaStep records progress of one saga step.
func (r *Repository) UpdateSagaStep(ctx context.Context, q database.Querier, membershipID string, column string, value string, overall string, errorCode string, nextAttemptAt *time.Time) error {
	// column is a fixed internal literal chosen by the caller from a closed
	// set, never client input.
	switch column {
	case "provider_resolution_status", "provider_identity_status", "association_status",
		"subwallet_status", "notification_status":
	default:
		return fmt.Errorf("providers: unknown saga column %q", column)
	}
	var code *string
	if errorCode != "" {
		code = &errorCode
	}
	_, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_provisioning_sagas SET
			`+column+` = $2,
			overall_status = $3,
			last_error_code = $4,
			next_attempt_at = $5,
			attempts = attempts + 1,
			version = version + 1,
			updated_at = now()
		WHERE membership_id = $1`, membershipID, value, overall, code, nextAttemptAt)
	if err != nil {
		return fmt.Errorf("providers: update saga step: %w", err)
	}
	return nil
}

// ScheduleSagaRetry sets when a saga is next attempted and why, without
// touching any step's recorded status: a retry is not evidence that a step
// regressed.
func (r *Repository) ScheduleSagaRetry(ctx context.Context, q database.Querier, membershipID string, overall string, reason string, nextAttemptAt time.Time) error {
	_, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_provisioning_sagas SET
			overall_status = $2,
			last_error_code = $3,
			next_attempt_at = $4,
			attempts = attempts + 1,
			version = version + 1,
			updated_at = now()
		WHERE membership_id = $1`, membershipID, overall, reason, nextAttemptAt)
	if err != nil {
		return fmt.Errorf("providers: schedule saga retry: %w", err)
	}
	return nil
}

// SetSagaAssociation records the owning service's association id and the
// version last observed, so the reconciler can read the provider's own
// decision back. A lower version never overwrites a higher one.
func (r *Repository) SetSagaAssociation(ctx context.Context, q database.Querier, membershipID string, associationID string, sourceVersion int64) error {
	_, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_provisioning_sagas SET
			association_id = $2,
			association_source_version = GREATEST(association_source_version, $3),
			version = version + 1,
			updated_at = now()
		WHERE membership_id = $1 AND (association_id IS NULL OR association_id = $2)`,
		membershipID, associationID, sourceVersion)
	if err != nil {
		return fmt.Errorf("providers: set saga association: %w", err)
	}
	return nil
}

// ClaimDueSagas returns sagas ready for another provisioning attempt.
func (r *Repository) ClaimDueSagas(ctx context.Context, limit int) ([]models.ProvisioningSaga, error) {
	rows, err := r.db.Query(ctx, `SELECT `+sagaColumns+`
		FROM fleet_partner_provider_provisioning_sagas
		WHERE overall_status IN ('IN_PROGRESS', 'RECONCILIATION_REQUIRED')
		  AND (next_attempt_at IS NULL OR next_attempt_at <= now())
		ORDER BY updated_at
		LIMIT $1
		FOR UPDATE SKIP LOCKED`, limit)
	if err != nil {
		return nil, fmt.Errorf("providers: claim sagas: %w", err)
	}
	defer rows.Close()

	var sagas []models.ProvisioningSaga
	for rows.Next() {
		saga, err := scanSagaRows(rows)
		if err != nil {
			return nil, err
		}
		sagas = append(sagas, *saga)
	}
	return sagas, rows.Err()
}

func scanSaga(row pgx.Row) (*models.ProvisioningSaga, error) {
	var saga models.ProvisioningSaga
	err := row.Scan(&saga.ID, &saga.OrganizationID, &saga.MembershipID, &saga.ProviderService,
		&saga.ProviderResolutionStatus, &saga.ProviderIdentityStatus, &saga.AssociationStatus,
		&saga.SubWalletStatus, &saga.NotificationStatus, &saga.OverallStatus, &saga.IdempotencyKey,
		&saga.Attempts, &saga.LastErrorCode, &saga.NextAttemptAt, &saga.Version,
		&saga.CreatedAt, &saga.UpdatedAt, &saga.AssociationID, &saga.AssociationSourceVersion)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("providers: scan saga: %w", err)
	}
	return &saga, nil
}

func scanSagaRows(rows pgx.Rows) (*models.ProvisioningSaga, error) {
	var saga models.ProvisioningSaga
	err := rows.Scan(&saga.ID, &saga.OrganizationID, &saga.MembershipID, &saga.ProviderService,
		&saga.ProviderResolutionStatus, &saga.ProviderIdentityStatus, &saga.AssociationStatus,
		&saga.SubWalletStatus, &saga.NotificationStatus, &saga.OverallStatus, &saga.IdempotencyKey,
		&saga.Attempts, &saga.LastErrorCode, &saga.NextAttemptAt, &saga.Version,
		&saga.CreatedAt, &saga.UpdatedAt, &saga.AssociationID, &saga.AssociationSourceVersion)
	if err != nil {
		return nil, fmt.Errorf("providers: scan saga: %w", err)
	}
	return &saga, nil
}

// ---- Sub-wallet links ----

// EnsureSubWalletLink creates the sub-wallet projection row.
func (r *Repository) EnsureSubWalletLink(ctx context.Context, q database.Querier, organizationID string, membershipID string, idempotencyKey string) error {
	_, err := q.Exec(ctx, `
		INSERT INTO fleet_partner_provider_subwallet_links
			(provider_membership_id, organization_id, status, idempotency_key, created_at, updated_at)
		VALUES ($1, $2, 'REQUESTED', $3, now(), now())
		ON CONFLICT (provider_membership_id) DO NOTHING`,
		membershipID, organizationID, idempotencyKey)
	if err != nil {
		return fmt.Errorf("providers: ensure subwallet link: %w", err)
	}
	return nil
}

// SetSubWalletStatus updates the sub-wallet projection. The account ID is
// stored only from a confirmed response or reconciliation.
func (r *Repository) SetSubWalletStatus(ctx context.Context, q database.Querier, membershipID string, status string, accountID string, sourceVersion int64) error {
	var account *string
	if accountID != "" {
		account = &accountID
	}
	_, err := q.Exec(ctx, `
		UPDATE fleet_partner_provider_subwallet_links SET
			status = $2, wallet_account_id = COALESCE($3, wallet_account_id),
			source_version = GREATEST(source_version, $4), synced_at = now(), updated_at = now()
		WHERE provider_membership_id = $1`, membershipID, status, account, sourceVersion)
	if err != nil {
		return fmt.Errorf("providers: set subwallet status: %w", err)
	}
	return nil
}

// GetSubWalletLink loads the sub-wallet projection.
func (r *Repository) GetSubWalletLink(ctx context.Context, organizationID string, membershipID string) (*models.SubWalletLink, error) {
	var link models.SubWalletLink
	err := r.db.QueryRow(ctx, `
		SELECT provider_membership_id, organization_id, wallet_account_id, status, idempotency_key,
			source_service, source_version, last_event_id, synced_at, created_at, updated_at
		FROM fleet_partner_provider_subwallet_links
		WHERE organization_id = $1 AND provider_membership_id = $2`, organizationID, membershipID).
		Scan(&link.ProviderMembershipID, &link.OrganizationID, &link.WalletAccountID, &link.Status,
			&link.IdempotencyKey, &link.SourceService, &link.SourceVersion, &link.LastEventID,
			&link.SyncedAt, &link.CreatedAt, &link.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("providers: scan subwallet link: %w", err)
	}
	return &link, nil
}
