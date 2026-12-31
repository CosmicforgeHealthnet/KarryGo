// Package hqverification gives hauling the verification status it never had
// and routes it through the HQ verification inbox (C6): truck providers and
// their trucks are submitted to verification-compliance-service and HQ's
// signed decisions are applied through Hauling's own provider and truck
// state. While the intake is configured the local approval route is off
// unless explicitly kept on.
package hqverification

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// Source is this service's identity on the intake.
const Source = vi.SourceHauling

var candidates = `
SELECT 'TRUCK_PROVIDER' AS subject_type, p.id::text AS subject_id,
       (SELECT l.organization_id::text FROM hauling_organization_provider_links l WHERE l.provider_id = p.id AND l.state = 'ACTIVE' ORDER BY l.organization_id LIMIT 1) AS organization_id,
       'hp:' || substr(md5(p.gov_id_url || '|' || p.driver_license_url || '|' || p.vehicle_reg_url), 1, 24) AS submission_ref,
       (SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', d.kind, 'url', d.url)), '[]'::jsonb)
          FROM (VALUES ('GOVT_ID', p.gov_id_url), ('DRIVER_LICENSE', p.driver_license_url), ('VEHICLE_REGISTRATION', p.vehicle_reg_url)) AS d(kind, url)
         WHERE d.url <> '') AS documents,
       ` + providerApplicant + ` AS applicant, NULL::text AS owner_id
  FROM truck_providers p
 WHERE p.verification_status IN ('unverified','rejected','more_info_required')
   AND p.gov_id_url <> '' AND p.driver_license_url <> ''
UNION ALL
SELECT 'VEHICLE', t.id::text,
       (SELECT l.organization_id::text FROM hauling_organization_truck_links l WHERE l.truck_id = t.id AND l.state = 'ACTIVE' ORDER BY l.organization_id LIMIT 1),
       'ht:' || substr(md5(t.id::text || ':' || t.created_at::text || ':' || t.plate_number), 1, 24),
       '[]'::jsonb,
       ` + truckApplicant + `, t.provider_id::text
  FROM trucks t LEFT JOIN truck_providers o ON o.id = t.provider_id
 WHERE t.verification_status = 'unverified'`

// What the HQ reviewer sees about who a case is for.
var (
	providerApplicant = vi.ApplicantSQL(
		"Name", "concat_ws(' ', NULLIF(p.first_name,''), NULLIF(p.last_name,''))",
		"Phone", "p.phone",
		"Email", "p.email",
		"Location", "concat_ws(', ', NULLIF(p.location_city,''), NULLIF(p.location_state,''))",
		"Driver's licence number", "p.driver_license_number",
		"Licence expiry", "p.license_expiry_date",
		"Guarantor", "concat_ws(' · ', NULLIF(p.guarantor_name,''), NULLIF(p.guarantor_phone,''))",
		"Emergency contact", "concat_ws(' · ', NULLIF(p.emergency_contact_name,''), NULLIF(p.emergency_contact_relationship,''), NULLIF(p.emergency_contact_phone,''))")
	truckApplicant = vi.ApplicantSQL(
		"Owner", "concat_ws(' ', NULLIF(o.first_name,''), NULLIF(o.last_name,''))",
		"Owner phone", "o.phone",
		"Truck", "concat_ws(' ', t.year::text, NULLIF(t.make,''), NULLIF(t.model,''))",
		"Type", "t.truck_type",
		"Colour", "t.color",
		"Plate number", "t.plate_number",
		"Capacity", "t.capacity_kg::text || ' kg'")
)

// NewSweeper builds the intake sweeper.
func NewSweeper(db *pgxpool.Pool) *vi.Sweeper {
	return &vi.Sweeper{DB: db, Source: Source, Query: candidates, OnEnqueue: func(ctx context.Context, tx pgx.Tx, c vi.Candidate) error {
		table := map[string]string{vi.SubjectTruckProvider: "truck_providers", vi.SubjectVehicle: "trucks"}[c.SubjectType]
		if table == "" {
			return nil
		}
		if table == "trucks" {
			_, err := tx.Exec(ctx, `UPDATE trucks SET verification_status='pending_review',status='inactive',updated_at=now() WHERE id::text=$1 AND verification_status='unverified' AND status='active'`, c.SubjectID)
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE `+table+` SET verification_status='pending_review', updated_at=now() WHERE id::text=$1 AND verification_status IN ('unverified','rejected','more_info_required')`, c.SubjectID)
		return err
	}}
}

// Applier applies HQ decisions. It satisfies verificationintake.Applier.
type Applier struct{}

func (Applier) ApplyVerificationDecision(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	var table string
	switch e.SubjectType {
	case vi.SubjectTruckProvider:
		table = "truck_providers"
	case vi.SubjectVehicle:
		table = "trucks"
	default:
		return vi.ErrSubjectNotFound
	}
	var id string
	if err := tx.QueryRow(ctx, `SELECT id::text FROM `+table+` WHERE id::text=$1 FOR UPDATE`, e.SubjectID).Scan(&id); errors.Is(err, pgx.ErrNoRows) {
		return vi.ErrSubjectNotFound
	} else if err != nil {
		return err
	}
	verification := map[string]string{vi.DecisionApprove: "verified", vi.DecisionReject: "rejected", vi.DecisionRequestMoreInfo: "more_info_required", vi.DecisionSuspend: "suspended"}[e.Decision]
	if verification == "" {
		return vi.ErrInvalid
	}
	var err error
	if table == "truck_providers" {
		// Approval completes onboarding (what the local approval did) and
		// lifts an HQ suspension; suspension stops all new work through the
		// existing status='active' gates.
		_, err = tx.Exec(ctx, `UPDATE truck_providers SET verification_status=$2,
			onboarding_status = CASE WHEN $2='verified' THEN 'complete' ELSE onboarding_status END,
			status = CASE WHEN $2='verified' AND status='suspended' AND verification_status='suspended' THEN 'active' WHEN $2='suspended' THEN 'suspended' ELSE status END,
			updated_at=now() WHERE id::text=$1`, e.SubjectID, verification)
	} else {
		_, err = tx.Exec(ctx, `UPDATE trucks SET verification_status=$2,
			status = CASE WHEN $2='verified' THEN 'active' WHEN $2 IN ('rejected','suspended','more_info_required') THEN 'inactive' ELSE status END,
			updated_at=now() WHERE id::text=$1`, e.SubjectID, verification)
	}
	if err != nil {
		return err
	}
	provider := e.SubjectID
	if table == "trucks" {
		if err = tx.QueryRow(ctx, "SELECT provider_id::text FROM trucks WHERE id::text=$1", id).Scan(&provider); err != nil {
			return err
		}
	}
	return vi.QueueNotice(ctx, tx, e, provider)
}
