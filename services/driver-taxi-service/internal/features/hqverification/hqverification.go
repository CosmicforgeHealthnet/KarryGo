// Package hqverification sends taxi driver and vehicle verification to the HQ
// verification inbox (verification-compliance-service) and applies HQ's
// decisions through Taxi's own provider status dimensions (C6).
//
// While the intake is configured, HQ is the decider: the local
// "approve everything" route is off unless explicitly kept on.
package hqverification

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// Source is this service's identity on the intake.
const Source = vi.SourceTaxi

// candidates: a driver whose onboarding is complete with documents uploaded
// and no identity decision yet (or a resubmission after a failed one), and
// every active vehicle not yet decided. submission_ref follows the documents,
// so only a real resubmission opens a new case.
var candidates = `
SELECT 'TAXI_DRIVER' AS subject_type, p.id::text AS subject_id, NULL::text AS organization_id,
       'td:' || substr(md5(p.gov_id_url || '|' || p.driver_license_url || '|' || p.vehicle_reg_url), 1, 24) AS submission_ref,
       (SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', d.kind, 'url', d.url)), '[]'::jsonb)
          FROM (VALUES ('GOVT_ID', p.gov_id_url), ('DRIVER_LICENSE', p.driver_license_url), ('VEHICLE_REGISTRATION', p.vehicle_reg_url)) AS d(kind, url)
         WHERE d.url <> '') AS documents,
       ` + driverApplicant + ` AS applicant, NULL::text AS owner_id
  FROM taxi_providers p
 WHERE p.onboarding_status = 'complete' AND p.account_status = 'active'
   AND p.identity_verification_status IN ('not_started','pending','failed')
   AND (p.gov_id_url <> '' OR p.driver_license_url <> '')
UNION ALL
SELECT 'VEHICLE', v.id::text, NULL::text,
       'tv:' || substr(md5(v.id::text || ':' || v.created_at::text || ':' || v.plate_number || ':' || p.vehicle_reg_url), 1, 24),
       CASE WHEN p.vehicle_reg_url <> '' THEN jsonb_build_array(jsonb_build_object('kind', 'VEHICLE_REGISTRATION', 'url', p.vehicle_reg_url)) ELSE '[]'::jsonb END,
       ` + vehicleApplicant + `, p.id::text
  FROM vehicles v JOIN taxi_providers p ON p.id = v.provider_id
 WHERE v.status = 'active' AND v.verification_status IN ('unverified','pending')`

// What the HQ reviewer sees about who a case is for.
var (
	driverApplicant = vi.ApplicantSQL(
		"Name", "concat_ws(' ', NULLIF(p.first_name,''), NULLIF(p.last_name,''))",
		"Phone", "p.phone",
		"Email", "p.email",
		"Location", "concat_ws(', ', NULLIF(p.location_city,''), NULLIF(p.location_state,''))",
		"Driver's licence number", "p.driver_license_number",
		"Licence expiry", "p.license_expiry_date",
		"Guarantor", "concat_ws(' · ', NULLIF(p.guarantor_name,''), NULLIF(p.guarantor_phone,''))",
		"Emergency contact", "concat_ws(' · ', NULLIF(p.emergency_contact_name,''), NULLIF(p.emergency_contact_relationship,''), NULLIF(p.emergency_contact_phone,''))")
	vehicleApplicant = vi.ApplicantSQL(
		"Driver", "concat_ws(' ', NULLIF(p.first_name,''), NULLIF(p.last_name,''))",
		"Driver phone", "p.phone",
		"Vehicle", "concat_ws(' ', v.year::text, NULLIF(v.make,''), NULLIF(v.model,''))",
		"Class", "v.vehicle_class",
		"Colour", "v.color",
		"Plate number", "v.plate_number",
		"Seats", "v.seats")
)

// NewSweeper builds the intake sweeper.
func NewSweeper(db *pgxpool.Pool) *vi.Sweeper {
	return &vi.Sweeper{DB: db, Source: Source, Query: candidates, OnEnqueue: func(ctx context.Context, tx pgx.Tx, c vi.Candidate) error {
		switch c.SubjectType {
		case vi.SubjectTaxiDriver:
			_, err := tx.Exec(ctx, `UPDATE taxi_providers SET identity_verification_status='pending',
				document_compliance_status=CASE WHEN document_compliance_status='not_started' THEN 'pending' ELSE document_compliance_status END, updated_at=now()
				WHERE id::text=$1 AND identity_verification_status IN ('not_started','failed')`, c.SubjectID)
			return err
		case vi.SubjectVehicle:
			if _, err := tx.Exec(ctx, `UPDATE vehicles SET verification_status='pending', updated_at=now() WHERE id::text=$1 AND verification_status='unverified'`, c.SubjectID); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, `UPDATE taxi_providers p SET vehicle_verification_status='pending', updated_at=now() FROM vehicles v
				WHERE v.id::text=$1 AND p.id=v.provider_id AND p.vehicle_verification_status='not_started'`, c.SubjectID)
			return err
		}
		return nil
	}}
}

// Applier applies HQ decisions. It satisfies verificationintake.Applier.
type Applier struct{}

func (Applier) ApplyVerificationDecision(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	switch e.SubjectType {
	case vi.SubjectTaxiDriver:
		if err := applyDriver(ctx, tx, e); err != nil {
			return err
		}
		return vi.QueueNotice(ctx, tx, e, e.SubjectID)
	case vi.SubjectVehicle:
		return applyVehicle(ctx, tx, e)
	}
	return vi.ErrSubjectNotFound
}

func applyDriver(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	var id string
	if err := tx.QueryRow(ctx, `SELECT id::text FROM taxi_providers WHERE id::text=$1 FOR UPDATE`, e.SubjectID).Scan(&id); errors.Is(err, pgx.ErrNoRows) {
		return vi.ErrSubjectNotFound
	} else if err != nil {
		return err
	}
	var err error
	switch e.Decision {
	case vi.DecisionApprove:
		// Same effect as the local approval, decided by HQ. An approval also
		// lifts an HQ suspension.
		_, err = tx.Exec(ctx, `UPDATE taxi_providers SET
			    account_status = CASE WHEN account_status='suspended' AND EXISTS (
 SELECT 1 FROM verification_subject_decisions d WHERE d.subject_id=$1 AND d.subject_type='TAXI_DRIVER' AND d.decision='SUSPEND')
 THEN 'active' ELSE account_status END,
			    identity_verification_status = 'verified',
			    document_compliance_status   = 'compliant',
			    vehicle_verification_status  = CASE
			        WHEN EXISTS (SELECT 1 FROM vehicles v WHERE v.provider_id = taxi_providers.id AND v.status = 'active' AND v.verification_status = 'verified')
			        THEN 'verified' ELSE vehicle_verification_status END,
			    vehicle_operational_status   = CASE
			        WHEN EXISTS (SELECT 1 FROM vehicles v WHERE v.provider_id = taxi_providers.id AND v.status = 'active' AND v.verification_status='verified')
			        THEN 'active' ELSE 'inactive' END,
			    updated_at = now()
			WHERE id::text = $1`, e.SubjectID)
	case vi.DecisionReject:
		_, err = tx.Exec(ctx, `UPDATE taxi_providers SET identity_verification_status='failed', document_compliance_status='pending', updated_at=now() WHERE id::text=$1`, e.SubjectID)
	case vi.DecisionRequestMoreInfo:
		_, err = tx.Exec(ctx, `UPDATE taxi_providers SET identity_verification_status='not_started', document_compliance_status='not_started', updated_at=now() WHERE id::text=$1`, e.SubjectID)
	case vi.DecisionSuspend:
		_, err = tx.Exec(ctx, `UPDATE taxi_providers SET account_status='suspended', updated_at=now() WHERE id::text=$1`, e.SubjectID)
	default:
		return vi.ErrInvalid
	}
	return err
}

func applyVehicle(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	var providerID string
	if err := tx.QueryRow(ctx, `SELECT provider_id::text FROM vehicles WHERE id::text=$1 FOR UPDATE`, e.SubjectID).Scan(&providerID); errors.Is(err, pgx.ErrNoRows) {
		return vi.ErrSubjectNotFound
	} else if err != nil {
		return err
	}
	status := map[string]string{vi.DecisionApprove: "verified", vi.DecisionReject: "rejected", vi.DecisionRequestMoreInfo: "unverified", vi.DecisionSuspend: "suspended"}[e.Decision]
	if status == "" {
		return vi.ErrInvalid
	}
	if _, err := tx.Exec(ctx, `UPDATE vehicles SET verification_status=$2, updated_at=now() WHERE id::text=$1`, e.SubjectID, status); err != nil {
		return err
	}
	// The provider's vehicle dimension follows its vehicles.
	_, err := tx.Exec(ctx, `UPDATE taxi_providers p SET vehicle_verification_status = CASE
		    WHEN EXISTS (SELECT 1 FROM vehicles v WHERE v.provider_id=p.id AND v.status='active' AND v.verification_status='verified') THEN 'verified'
		    WHEN $2 = 'rejected' THEN 'failed' ELSE 'pending' END,
		  vehicle_operational_status = CASE
		    WHEN p.identity_verification_status='verified' AND EXISTS (SELECT 1 FROM vehicles v WHERE v.provider_id=p.id AND v.status='active' AND v.verification_status='verified') THEN 'active'
		    ELSE 'inactive' END,
		  updated_at = now()
		WHERE p.id::text=$1`, providerID, status)
	if err != nil {
		return err
	}
	return vi.QueueNotice(ctx, tx, e, providerID)
}
