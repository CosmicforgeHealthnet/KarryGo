package app

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	compliancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	complianceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/usecases"
	privateusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// VerificationRevocationAdapter connects consumed verification revocations
// (synchronization) to compliance restrictions and private assignments
// (Section 66 COMP-002). A revoked platform provider restricts every
// organization membership that links it; a revoked platform vehicle restricts
// the organization assets that reference it. Their open private assignments
// are withdrawn in the same transaction and flagged for reassignment. A
// subject the organization does not hold changes nothing.
type VerificationRevocationAdapter struct {
	Compliance *complianceusecases.Service
	Private    *privateusecases.Service
}

// NewVerificationRevocationAdapter builds the adapter.
func NewVerificationRevocationAdapter(compliance *complianceusecases.Service, private *privateusecases.Service) VerificationRevocationAdapter {
	return VerificationRevocationAdapter{Compliance: compliance, Private: private}
}

// HandleVerificationRevocation implements synchronization.RevocationHandler.
func (a VerificationRevocationAdapter) HandleVerificationRevocation(ctx context.Context, tx pgx.Tx, r synchronization.VerificationRevocation) error {
	if a.Compliance == nil {
		return errors.New("compliance restriction service unavailable")
	}
	var subjects, references []string
	restrictionType, column := "PROVIDER", "provider_membership_id"
	switch r.SubjectType {
	case "PROVIDER":
		ref := revocationReference(r.ProviderID, r.SubjectReference)
		ids, err := collectIDs(ctx, tx, `SELECT id FROM fleet_partner_organization_provider_memberships WHERE organization_id=$1 AND provider_id=$2 ORDER BY id`, r.OrganizationID, ref)
		if err != nil {
			return err
		}
		subjects, references = ids, ids
	case "VEHICLE":
		restrictionType, column = "ASSET", "vehicle_or_truck_reference"
		ref := revocationReference(r.VehicleID, r.SubjectReference)
		rows, err := tx.Query(ctx, `SELECT id,platform_vehicle_id FROM fleet_partner_assets WHERE organization_id=$1 AND (platform_vehicle_id=$2 OR id=$2) ORDER BY id`, r.OrganizationID, ref)
		if err != nil {
			return err
		}
		for rows.Next() {
			var id, platform string
			if err = rows.Scan(&id, &platform); err != nil {
				rows.Close()
				return err
			}
			subjects = append(subjects, id)
			references = append(references, id)
			if platform != "" {
				references = append(references, platform)
			}
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return err
		}
	default:
		return nil
	}
	if len(subjects) == 0 {
		return nil
	}
	t := tenant.Context{OrganizationID: r.OrganizationID, ActorType: tenant.ActorTypeSystem, ActorID: "verification-revocation", CorrelationID: r.EventID}
	reason := "VERIFICATION_" + strings.ToUpper(r.State)
	for _, subject := range subjects {
		if _, err := a.Compliance.RestrictTx(ctx, tx, t, compliancemodels.RestrictInput{SubjectType: restrictionType, SubjectReference: subject,
			ReasonCode: reason, SourceType: "PLATFORM_VERIFICATION", SourceReference: r.Producer + ":" + r.SubjectType + ":" + r.SubjectReference,
			Severity: "CRITICAL"}); err != nil {
			return err
		}
	}
	if a.Private == nil {
		return nil
	}
	assignments, err := collectIDs(ctx, tx, `SELECT id FROM fleet_partner_private_assignments WHERE organization_id=$1 AND `+column+` = ANY($2) AND status IN('PENDING_PROVIDER_RESPONSE','ACCEPTED','READY_FOR_EXECUTION') ORDER BY id`, r.OrganizationID, references)
	if err != nil {
		return err
	}
	_, err = a.Private.CancelForRevocationTx(ctx, tx, r.OrganizationID, assignments, reason)
	return err
}

func collectIDs(ctx context.Context, tx pgx.Tx, query string, args ...any) ([]string, error) {
	rows, err := tx.Query(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

func revocationReference(values ...string) string {
	for _, v := range values {
		if v = strings.TrimSpace(v); v != "" {
			return v
		}
	}
	return ""
}
