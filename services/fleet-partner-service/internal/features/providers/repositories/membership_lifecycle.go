package repositories

import (
	"context"
	"fmt"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
)

// SetUnavailability records why and until when a membership is temporarily
// unavailable; an empty reason clears it.
func (r *Repository) SetUnavailability(ctx context.Context, q database.Querier, organizationID, membershipID, reason string, until *time.Time, setBy string) error {
	_, err := q.Exec(ctx, `UPDATE fleet_partner_organization_provider_memberships
		SET unavailable_reason = $3, unavailable_until = $4, unavailable_set_by = $5
		WHERE organization_id = $1 AND id = $2`, organizationID, membershipID, reason, until, setBy)
	if err != nil {
		return fmt.Errorf("providers: set unavailability: %w", err)
	}
	return nil
}

// UnavailabilitySetBy returns who marked the membership temporarily
// unavailable ("" when it is not marked).
func (r *Repository) UnavailabilitySetBy(ctx context.Context, organizationID, membershipID string) (string, error) {
	var setBy string
	err := r.db.QueryRow(ctx, `SELECT unavailable_set_by FROM fleet_partner_organization_provider_memberships
		WHERE organization_id = $1 AND id = $2`, organizationID, membershipID).Scan(&setBy)
	if err != nil {
		return "", fmt.Errorf("providers: unavailability set by: %w", err)
	}
	return setBy, nil
}

// ActivationReadiness reports the Section 58.2 service-role and compliance
// gates. The service role holds when the membership has a supported service
// category and, if the organization recorded capabilities for it, at least
// one is in force. Compliance is clear when no restriction is applied (or
// awaiting clearance) and no compliance status is non-compliant, expired or
// restricted for the membership or its provider identity.
func (r *Repository) ActivationReadiness(ctx context.Context, organizationID, membershipID, providerID string) (serviceRole bool, complianceClear bool, err error) {
	err = r.db.QueryRow(ctx, `
		SELECT
		  m.service_category IN ('DISPATCH','TAXI','HAULING')
		  AND (NOT EXISTS (SELECT 1 FROM fleet_partner_provider_capabilities c
		                   WHERE c.organization_id = m.organization_id AND c.membership_id = m.id)
		       OR EXISTS (SELECT 1 FROM fleet_partner_provider_capabilities c
		                  WHERE c.organization_id = m.organization_id AND c.membership_id = m.id
		                    AND c.status = 'ACTIVE' AND c.valid_from <= now()
		                    AND (c.valid_until IS NULL OR c.valid_until > now()))),
		  NOT EXISTS (SELECT 1 FROM fleet_partner_restrictions x
		              WHERE x.organization_id = m.organization_id AND x.subject_type = 'PROVIDER'
		                AND x.subject_reference IN (m.id, $3) AND x.state IN ('APPLIED','CLEAR_PENDING'))
		  AND NOT EXISTS (SELECT 1 FROM fleet_partner_compliance_statuses cs
		              WHERE cs.organization_id = m.organization_id AND cs.subject_type = 'PROVIDER'
		                AND cs.subject_reference IN (m.id, $3) AND cs.state IN ('NON_COMPLIANT','EXPIRED','RESTRICTED'))
		FROM fleet_partner_organization_provider_memberships m
		WHERE m.organization_id = $1 AND m.id = $2`, organizationID, membershipID, providerID).Scan(&serviceRole, &complianceClear)
	if err != nil {
		return false, false, fmt.Errorf("providers: activation readiness: %w", err)
	}
	return serviceRole, complianceClear, nil
}

func (r *Repository) refs(ctx context.Context, query string, args ...any) ([]models.MembershipRef, error) {
	rows, err := r.db.Query(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []models.MembershipRef
	for rows.Next() {
		var ref models.MembershipRef
		if err := rows.Scan(&ref.OrganizationID, &ref.MembershipID, &ref.InvitationID); err != nil {
			return nil, err
		}
		out = append(out, ref)
	}
	return out, rows.Err()
}

// DueUnavailabilityEnds lists TEMPORARILY_UNAVAILABLE memberships whose
// end time has passed.
func (r *Repository) DueUnavailabilityEnds(ctx context.Context, now time.Time, limit int) ([]models.MembershipRef, error) {
	return r.refs(ctx, `SELECT organization_id, id, '' FROM fleet_partner_organization_provider_memberships
		WHERE status = 'TEMPORARILY_UNAVAILABLE' AND unavailable_until IS NOT NULL AND unavailable_until <= $1
		ORDER BY unavailable_until, id LIMIT $2`, now, limit)
}

// DueExpiredInvitations lists memberships still waiting on a provider whose
// pending invitation deadline has passed.
func (r *Repository) DueExpiredInvitations(ctx context.Context, now time.Time, limit int) ([]models.MembershipRef, error) {
	return r.refs(ctx, `SELECT m.organization_id, m.id, i.id
		FROM fleet_partner_organization_provider_memberships m
		JOIN fleet_partner_provider_invitations i ON i.organization_id = m.organization_id AND i.membership_id = m.id
		WHERE m.status IN ('INVITED','PENDING_PROVIDER_ACCEPTANCE') AND i.status IN ('PENDING','EXPIRED') AND i.expires_at <= $1
		  AND NOT EXISTS (SELECT 1 FROM fleet_partner_provider_invitations newer WHERE newer.membership_id = m.id AND newer.status = 'PENDING' AND newer.expires_at > $1)
		ORDER BY i.expires_at, m.id LIMIT $2`, now, limit)
}

// EndingMemberships lists ENDING memberships for the offboarding worker.
func (r *Repository) EndingMemberships(ctx context.Context, limit int) ([]models.MembershipRef, error) {
	return r.refs(ctx, `SELECT organization_id, id, '' FROM fleet_partner_organization_provider_memberships
		WHERE status = 'ENDING' ORDER BY ending_at NULLS FIRST, id LIMIT $1`, limit)
}
