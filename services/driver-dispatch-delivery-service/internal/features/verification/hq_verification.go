package verification

// C6: HQ verification. A rider's completed document submission, and every
// bike the rider adds, is sent to verification-compliance-service (where HQ
// staff decide it through the admin bridge). The decision returns as a signed
// callback and is applied here, through Dispatch's own verification steps,
// provider verification status and availability gate. Dispatch never decides
// its own riders while the HQ intake is configured, unless the local review
// route is explicitly kept on.

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/fleetplatform"
	"cosmicforge/logistics/shared/go/fleetevents"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// HQSource is this service's identity on the intake.
const HQSource = vi.SourceDispatch

// hqCandidates detects completed submissions from committed state: a rider
// whose identity and face steps are submitted or approved with at least one
// manual step awaiting review, and every active bike not yet decided.
// submission_ref changes whenever the rider resubmits or a bike document is
// added, so each resubmission is a new case and a re-sweep never duplicates.
var hqCandidates = `
SELECT 'DISPATCH_RIDER' AS subject_type, p.id::text AS subject_id, NULL::text AS organization_id,
       'rs:' || substr(md5(string_agg(s.step || ':' || s.status || ':' || COALESCE(s.submitted_at::text,''), ',' ORDER BY s.step)), 1, 24) AS submission_ref,
       COALESCE((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('kind', upper(d.document_type), 'url', d.file_url, 'content_type', NULLIF(d.mime_type,''))) ORDER BY d.uploaded_at, d.id)
                 FROM verification_documents d WHERE d.provider_id = p.id), '[]'::jsonb) AS documents,
       ` + riderApplicant + ` AS applicant, NULL::text AS owner_id
  FROM providers p JOIN verification_steps s ON s.provider_id = p.id AND s.step IN ('identity','licence','face')
 WHERE p.verification_status <> 'suspended'
 GROUP BY p.id
HAVING count(*) FILTER (WHERE s.step IN ('identity','face') AND s.status IN ('submitted','approved')) = 2
   AND bool_or(s.status = 'submitted')
UNION ALL
SELECT 'VEHICLE', b.id::text, NULL::text,
       'bk:' || substr(md5(b.id::text || ':' || b.created_at::text || ':' || COALESCE((SELECT string_agg(d.id::text, ',' ORDER BY d.id) FROM bike_documents d WHERE d.bike_id = b.id), '')), 1, 24),
       COALESCE((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('kind', upper(d.document_type), 'url', d.file_url, 'content_type', NULLIF(d.mime_type,''))) ORDER BY d.uploaded_at, d.id)
                 FROM bike_documents d WHERE d.bike_id = b.id), '[]'::jsonb),
       ` + bikeApplicant + `, b.provider_id::text
  FROM bikes b LEFT JOIN providers o ON o.id = b.provider_id
 WHERE b.is_active AND b.verification_status IN ('unverified','pending')`

// What the HQ reviewer sees about who a case is for.
var (
	riderApplicant = vi.ApplicantSQL(
		"Name", "p.full_name",
		"Phone", "p.phone",
		"Email", "p.email",
		"Location", "concat_ws(', ', NULLIF(p.city,''), NULLIF(p.state,''), NULLIF(p.country,''))",
		"Works as", "p.operation_type")
	bikeApplicant = vi.ApplicantSQL(
		"Rider", "o.full_name",
		"Rider phone", "o.phone",
		"Bike", "concat_ws(' ', b.year::text, NULLIF(b.brand,''), NULLIF(b.model,''))",
		"Type", "b.bike_type",
		"Colour", "b.color",
		"Plate number", "b.plate_number",
		"Engine", "b.engine_cc::text || ' cc'",
		"Chassis number", "b.chassis_number")
)

// NewHQSweeper builds the intake sweeper.
func NewHQSweeper(db *pgxpool.Pool) *vi.Sweeper {
	return &vi.Sweeper{DB: db, Source: HQSource, Query: hqCandidates, OnEnqueue: func(ctx context.Context, tx pgx.Tx, c vi.Candidate) error {
		switch c.SubjectType {
		case vi.SubjectDispatchRider:
			_, err := tx.Exec(ctx, `UPDATE providers SET verification_status='pending_review', updated_at=now() WHERE id::text=$1 AND verification_status IN ('unverified','rejected')`, c.SubjectID)
			return err
		case vi.SubjectVehicle:
			_, err := tx.Exec(ctx, `UPDATE bikes SET verification_status='pending', updated_at=now() WHERE id::text=$1 AND verification_status='unverified'`, c.SubjectID)
			return err
		}
		return nil
	}}
}

// ApplyVerificationDecision applies an HQ decision through Dispatch's own
// verification state. It satisfies verificationintake.Applier.
func (r *PostgresRepository) ApplyVerificationDecision(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	switch e.SubjectType {
	case vi.SubjectDispatchRider:
		if err := r.applyRiderDecision(ctx, tx, e); err != nil {
			return err
		}
		return vi.QueueNotice(ctx, tx, e, e.SubjectID)
	case vi.SubjectVehicle:
		return r.applyBikeDecision(ctx, tx, e)
	}
	return vi.ErrSubjectNotFound
}

func (r *PostgresRepository) applyRiderDecision(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	var status string
	if err := tx.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id::text=$1 FOR UPDATE`, e.SubjectID).Scan(&status); errors.Is(err, pgx.ErrNoRows) {
		return vi.ErrSubjectNotFound
	} else if err != nil {
		return err
	}
	switch e.Decision {
	case vi.DecisionApprove:
		if _, err := tx.Exec(ctx, `UPDATE verification_steps SET status='approved', reviewed_at=now(), rejection_reason=NULL, updated_at=now()
			WHERE provider_id::text=$1 AND step IN ('identity','licence','face') AND status='submitted'`, e.SubjectID); err != nil {
			return err
		}
		// An approval also lifts an HQ suspension; the gate below then
		// decides between verified and still waiting on the bike.
		if _, err := tx.Exec(ctx, `UPDATE providers SET verification_status='pending_review', verification_suspension_reason='', verification_source_version=verification_source_version+1, updated_at=now()
			WHERE id::text=$1 AND verification_status<>'verified'`, e.SubjectID); err != nil {
			return err
		}
		return r.hqVerifiedGate(ctx, tx, e.SubjectID)
	case vi.DecisionReject, vi.DecisionRequestMoreInfo:
		next, note := "rejected", "HQ_REJECTED:"+e.ReasonCode
		if e.Decision == vi.DecisionRequestMoreInfo {
			next, note = "unverified", "HQ_MORE_INFO:"+e.ReasonCode
		}
		if _, err := tx.Exec(ctx, `UPDATE verification_steps SET status='rejected', reviewed_at=now(), rejection_reason=$2, updated_at=now()
			WHERE provider_id::text=$1 AND step IN ('identity','licence','face') AND status='submitted'`, e.SubjectID, note); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE providers SET verification_status=$2, verification_source_version=verification_source_version+1, updated_at=now() WHERE id::text=$1`, e.SubjectID, next); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE provider_availability SET verified_to_go_online=false, last_changed_at=now() WHERE provider_id::text=$1`, e.SubjectID); err != nil {
			return err
		}
		return fleetplatform.EmitProvider(ctx, r.platform, tx, fleetevents.EventProviderVerificationChanged, e.SubjectID, fleetevents.NormalizeVerificationState(next), "HQ_"+e.ReasonCode)
	case vi.DecisionSuspend:
		var version int64
		if err := tx.QueryRow(ctx, `UPDATE providers SET verification_status='suspended', verification_suspension_reason=$2, verification_source_version=verification_source_version+1, updated_at=now()
			WHERE id::text=$1 RETURNING verification_source_version`, e.SubjectID, e.ReasonCode).Scan(&version); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE provider_availability SET verified_to_go_online=false, last_changed_at=now() WHERE provider_id::text=$1`, e.SubjectID); err != nil {
			return err
		}
		payload, err := json.Marshal(VerificationSuspendedPayload{Event: TopicVerificationSuspended, EventVersion: 1, CorrelationID: "hq-verification:" + e.CaseID, ProviderID: e.SubjectID, SourceVersion: version, ReasonCode: e.ReasonCode, CreatedAt: time.Now().UTC()})
		if err != nil {
			return err
		}
		sum := sha256.Sum256(payload)
		if _, err = tx.Exec(ctx, `INSERT INTO dispatch_marketplace_outbox(event_type,schema_version,aggregate_type,aggregate_id,aggregate_version,payload,payload_hash,correlation_id,causation_id,status)
			VALUES($1,1,'PROVIDER',$2,$3,$4,$5,$6,$7,'PENDING') ON CONFLICT(aggregate_type,aggregate_id,aggregate_version,event_type) DO NOTHING`,
			TopicVerificationSuspended, e.SubjectID, version, payload, hex.EncodeToString(sum[:]), "hq-verification:"+e.CaseID, "hq-verification"); err != nil {
			return err
		}
		return fleetplatform.EmitProvider(ctx, r.platform, tx, fleetevents.EventProviderVerificationChanged, e.SubjectID, fleetevents.VerificationSuspended, e.ReasonCode)
	}
	return vi.ErrInvalid
}

func (r *PostgresRepository) applyBikeDecision(ctx context.Context, tx pgx.Tx, e vi.DecisionEvent) error {
	var providerID string
	if err := tx.QueryRow(ctx, `SELECT provider_id::text FROM bikes WHERE id::text=$1 FOR UPDATE`, e.SubjectID).Scan(&providerID); errors.Is(err, pgx.ErrNoRows) {
		return vi.ErrSubjectNotFound
	} else if err != nil {
		return err
	}
	// Serialize the availability calculation across decisions for different bikes.
	if _, err := tx.Exec(ctx, `SELECT id FROM providers WHERE id::text=$1 FOR UPDATE`, providerID); err != nil {
		return err
	}
	bike, step, note := map[string]string{vi.DecisionApprove: "verified", vi.DecisionReject: "rejected", vi.DecisionRequestMoreInfo: "unverified", vi.DecisionSuspend: "suspended"}[e.Decision], "rejected", "HQ_"+e.ReasonCode
	if e.Decision == vi.DecisionApprove {
		step, note = "approved", ""
	}
	if _, err := tx.Exec(ctx, `UPDATE bikes SET verification_status=$2, updated_at=now() WHERE id::text=$1`, e.SubjectID, bike); err != nil {
		return err
	}
	// A rejected secondary bike must not invalidate another approved bike.
	if e.Decision != vi.DecisionApprove {
		var other bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM bikes WHERE provider_id::text=$1 AND is_active AND verification_status='verified')`, providerID).Scan(&other); err != nil {
			return err
		}
		if other {
			return vi.QueueNotice(ctx, tx, e, providerID)
		}
		if _, err := tx.Exec(ctx, `UPDATE providers SET verification_status='pending_review', verification_source_version=verification_source_version+1, updated_at=now()
			WHERE id::text=$1 AND verification_status='verified'`, providerID); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE provider_availability SET verified_to_go_online=false,last_changed_at=now() WHERE provider_id::text=$1`, providerID); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(ctx, `UPDATE verification_steps SET status=$2, reviewed_at=now(), rejection_reason=NULLIF($3,''), updated_at=now() WHERE provider_id::text=$1 AND step='vehicle'`, providerID, step, note); err != nil {
		return err
	}
	if err := fleetplatform.EmitVehicle(ctx, r.platform, tx, providerID, e.SubjectID, fleetevents.NormalizeVerificationState(bike), "HQ_"+e.Decision); err != nil {
		return err
	}
	if e.Decision == vi.DecisionApprove {
		if err := r.hqVerifiedGate(ctx, tx, providerID); err != nil {
			return err
		}
	}
	return vi.QueueNotice(ctx, tx, e, providerID)
}

// hqVerifiedGate marks a rider verified (and lets them go online) once every
// required step is approved, mirroring the existing fully-approved gate.
func (r *PostgresRepository) hqVerifiedGate(ctx context.Context, tx pgx.Tx, providerID string) error {
	tag, err := tx.Exec(ctx, `UPDATE providers p SET verification_status='verified', verification_source_version=verification_source_version+1, updated_at=now()
		WHERE p.id::text=$1 AND p.verification_status IN ('unverified','pending_review')
		  AND EXISTS (SELECT 1 FROM bikes b WHERE b.provider_id=p.id AND b.is_active AND b.verification_status='verified')
 AND (SELECT count(*) FROM verification_steps s WHERE s.provider_id=p.id AND s.step IN ('identity','vehicle','face','guarantor','emergency') AND s.status='approved') = 5`, providerID)
	if err != nil || tag.RowsAffected() == 0 {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE provider_availability SET verified_to_go_online=true, last_changed_at=now() WHERE provider_id::text=$1`, providerID); err != nil {
		return err
	}
	return fleetplatform.EmitProvider(ctx, r.platform, tx, fleetevents.EventProviderVerificationChanged, providerID, fleetevents.VerificationVerified, "HQ_APPROVED")
}
