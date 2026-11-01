package commercemission

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// Driving a commerce mission from the ordinary rider trip.
//
// A commerce mission is executed by a normal Dispatch booking and trip, and
// the rider app moves that trip with the ordinary trip endpoints (arrive,
// start, proof, complete). Before this file the mission only moved through
// the dedicated commerce stop endpoints, so a rider who used the trip
// endpoints delivered the food while the mission still read ASSIGNED with
// every stop AWAITING_PICKUP: Vendor never heard "picked up" or "delivered",
// the order sat at READY, and completion was refused for missing pickups.
//
// The trip is now the source of truth for an ordinary mission's progress.
// SyncCommerceTrip reads the trip's state and catches the mission up through
// the same stop, parcel, custody and outbox writes the commerce endpoints
// use, emitting the same events to Vendor. It is idempotent: each step only
// applies to stops and parcels that have not reached it yet, so the trip
// endpoint (immediately) and the recovery worker (as a backstop) can both
// call it. Completion reuses ReconcileCompleted unchanged.
//
// Replacement and transfer flows keep their own machinery: a mission with a
// replacement in progress is left to it.

const (
	tripStageNone = iota
	tripStageAssigned
	tripStageArrived
	tripStagePickedUp
	tripStageCompleted
)

// tripProgressStage maps a trip status onto how far the mission must be.
func tripProgressStage(status string) int {
	switch strings.ToLower(strings.TrimSpace(status)) {
	case "assigned", "en_route_pickup":
		return tripStageAssigned
	case "arrived_pickup":
		return tripStageArrived
	case "in_progress", "proof_submitted":
		return tripStagePickedUp
	case "completed":
		return tripStageCompleted
	default:
		return tripStageNone
	}
}

// tripSyncFrozenStates are runtime states the trip sync must not overwrite: the
// mission is finished, or another workflow (return, transfer) owns it.
var tripSyncFrozenStates = map[string]bool{
	"COMPLETED": true, "CANCELLED": true, "EXHAUSTED": true, "RETURN_REQUIRED": true,
	"RETURNING": true, "RETURNED": true, "TRANSFER_PENDING": true, "PICKUP_BLOCKED": true,
}

// SyncCommerceTrip catches the commerce mission executed by this trip up with
// the trip. A trip that executes no commerce mission is ignored.
func (r *Repository) SyncCommerceTrip(ctx context.Context, tripID string) error {
	return r.syncCommerceTrip(ctx, tripID, time.Now().UTC())
}

// CommercePickupVerified reports whether the trip's commerce pickup was
// verified at the store through the commerce handover (Vendor confirmed the
// rider's code for every stop). That is the commerce equivalent of the
// customer verifying the rider, so it unblocks the ordinary trip start.
func (r *Repository) CommercePickupVerified(ctx context.Context, tripID string) (bool, error) {
	if r == nil || r.db == nil || strings.TrimSpace(tripID) == "" {
		return false, nil
	}
	var total, verified int
	err := r.db.QueryRow(ctx, `SELECT count(s.id),count(s.id) FILTER (WHERE s.handover_status IN ('VERIFIED','CONSUMED') OR s.status IN ('PICKED_UP','SKIPPED','RETURNED'))
		  FROM trips t JOIN commerce_missions m ON m.booking_id=t.booking_id
		  JOIN commerce_mission_stops s ON s.commerce_mission_id=m.id
		 WHERE t.id=$1::uuid AND m.plan_version>0`, tripID).Scan(&total, &verified)
	if err != nil {
		return false, err
	}
	return total > 0 && verified == total, nil
}

type tripSyncMission struct {
	ID, Ref, State, Replacement, TripID, ProviderID string
	Version                                         int64
}

func (r *Repository) syncCommerceTrip(ctx context.Context, tripID string, now time.Time) error {
	if r == nil || r.db == nil || strings.TrimSpace(tripID) == "" {
		return nil
	}
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	var mission tripSyncMission
	var tripStatus, providerID string
	err = tx.QueryRow(ctx, `SELECT m.id::text,m.canonical_ref,m.runtime_state,m.replacement_state,m.source_version,
		       COALESCE(m.trip_id::text,''),COALESCE(m.current_provider_id::text,''),t.status,t.provider_id::text
		  FROM trips t JOIN commerce_missions m ON m.booking_id=t.booking_id
		 WHERE t.id=$1::uuid AND m.plan_version>0
		 FOR UPDATE OF m`, tripID).Scan(&mission.ID, &mission.Ref, &mission.State, &mission.Replacement,
		&mission.Version, &mission.TripID, &mission.ProviderID, &tripStatus, &providerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	stage := tripProgressStage(tripStatus)
	if stage == tripStageNone || mission.Replacement != "NONE" || tripSyncFrozenStates[mission.State] ||
		(mission.TripID != "" && mission.TripID != tripID) {
		// Release the row lock before completion opens its own transaction.
		_ = tx.Rollback(ctx)
		if stage == tripStageCompleted && mission.State != "COMPLETED" && mission.TripID == tripID {
			return r.ReconcileCompleted(ctx, runtimeFact{MissionID: mission.ID, MissionRef: mission.Ref, ProviderID: providerID, TripID: tripID}, now)
		}
		return nil
	}

	if mission.TripID == "" || mission.ProviderID != providerID {
		if err = r.recordTripAssignmentTx(ctx, tx, &mission, tripID, providerID, now); err != nil {
			return err
		}
	}
	if stage >= tripStageArrived {
		if err = r.recordTripArrivalTx(ctx, tx, &mission, now); err != nil {
			return err
		}
	}
	if stage >= tripStagePickedUp {
		if err = r.recordTripPickupTx(ctx, tx, &mission, tripID, providerID, now); err != nil {
			return err
		}
	}
	if err = tx.Commit(ctx); err != nil {
		return err
	}
	if stage == tripStageCompleted {
		return r.ReconcileCompleted(ctx, runtimeFact{MissionID: mission.ID, MissionRef: mission.Ref, ProviderID: providerID, TripID: tripID}, now)
	}
	return nil
}

// recordTripAssignmentTx is ReconcileAssigned for a mission whose rider trip
// already exists: it names the rider and tells Vendor who is coming.
func (r *Repository) recordTripAssignmentTx(ctx context.Context, tx pgx.Tx, mission *tripSyncMission, tripID, providerID string, now time.Time) error {
	mission.Version++
	if _, err := tx.Exec(ctx, `UPDATE commerce_missions SET trip_id=$2::uuid,current_provider_id=$3::uuid,runtime_state='ASSIGNED',
		queue_state='ASSIGNED',search_deadline_at=NULL,ever_assigned=true,source_version=$4,reason_code='',updated_at=$5
		WHERE id=$1::uuid`, mission.ID, tripID, providerID, mission.Version, now); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE commerce_mission_assignment_attempts SET trip_id=$2::uuid,provider_id=$3::uuid,state='ASSIGNED'
		WHERE commerce_mission_id=$1::uuid AND ended_at IS NULL`, mission.ID, tripID, providerID); err != nil {
		return err
	}
	mission.TripID, mission.ProviderID, mission.State = tripID, providerID, "ASSIGNED"
	return r.emitRuntimeEventTx(ctx, tx, mission.ID, mission.Ref, "ASSIGNED", "ASSIGNED", "", mission.Version, now)
}

// recordTripArrivalTx marks the next pickup stop ARRIVED when the rider
// reports arrival on the trip. The trip-level pickup credential is what the
// rider shows; the stop's own commerce handover is left untouched.
func (r *Repository) recordTripArrivalTx(ctx context.Context, tx pgx.Tx, mission *tripSyncMission, now time.Time) error {
	var arrivedAlready bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM commerce_mission_stops WHERE commerce_mission_id=$1::uuid
		AND (status IN ('ARRIVED','READY_FOR_HANDOVER') OR (status='PICKED_UP' AND arrived_at IS NOT NULL)))`, mission.ID).Scan(&arrivedAlready); err != nil {
		return err
	}
	if arrivedAlready {
		return nil
	}
	var stopRef, handoverStatus string
	err := tx.QueryRow(ctx, `SELECT stop_ref,handover_status FROM commerce_mission_stops WHERE commerce_mission_id=$1::uuid
		AND status='AWAITING_PICKUP' ORDER BY sequence LIMIT 1 FOR UPDATE`, mission.ID).Scan(&stopRef, &handoverStatus)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_mission_stops SET status='ARRIVED',arrived_at=COALESCE(arrived_at,$3),updated_at=$3
		WHERE commerce_mission_id=$1::uuid AND stop_ref=$2`, mission.ID, stopRef, now); err != nil {
		return err
	}
	mission.Version++
	if _, err = tx.Exec(ctx, `UPDATE commerce_missions SET runtime_state='PICKING_UP',queue_state='ASSIGNED',source_version=$2,updated_at=$3
		WHERE id=$1::uuid`, mission.ID, mission.Version, now); err != nil {
		return err
	}
	mission.State = "PICKING_UP"
	return r.emitStopEvent(ctx, tx, mission.ID, mission.Ref, stopRef, "ARRIVED", handoverStatus, mission.Version, now)
}

// recordTripPickupTx records that the rider collected the goods: the trip
// only starts once the pickup was verified, so every outstanding stop is
// picked up, custody moves to the rider and the mission is in transit.
func (r *Repository) recordTripPickupTx(ctx context.Context, tx pgx.Tx, mission *tripSyncMission, tripID, providerID string, now time.Time) error {
	rows, err := tx.Query(ctx, `SELECT stop_ref FROM commerce_mission_stops WHERE commerce_mission_id=$1::uuid
		AND status NOT IN ('PICKED_UP','SKIPPED','RETURNED') ORDER BY sequence`, mission.ID)
	if err != nil {
		return err
	}
	var pending []string
	for rows.Next() {
		var ref string
		if err = rows.Scan(&ref); err != nil {
			rows.Close()
			return err
		}
		pending = append(pending, ref)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	if len(pending) > 0 {
		mission.Version++
		for _, stopRef := range pending {
			if _, err = tx.Exec(ctx, `UPDATE commerce_mission_stops SET status='PICKED_UP',handover_status='CONSUMED',
				arrived_at=COALESCE(arrived_at,$3),completed_at=COALESCE(completed_at,$3),
				manifest_frozen_at=COALESCE(manifest_frozen_at,$3),updated_at=$3
				WHERE commerce_mission_id=$1::uuid AND stop_ref=$2`, mission.ID, stopRef, now); err != nil {
				return err
			}
			if _, err = tx.Exec(ctx, `UPDATE commerce_mission_parcels p SET status='PICKED_UP',custodian_type='PROVIDER',custodian_ref=$3,
				picked_up_at=COALESCE(p.picked_up_at,$4),manifest_frozen_at=COALESCE(p.manifest_frozen_at,$4),updated_at=$4
				FROM commerce_mission_stops s WHERE p.stop_id=s.id AND s.commerce_mission_id=$1::uuid AND s.stop_ref=$2
				AND p.status='AWAITING_PICKUP'`, mission.ID, stopRef, providerID, now); err != nil {
				return err
			}
			if err = r.collectCustodyTx(ctx, tx, mission.ID, stopRef, providerID,
				"trip-pickup:"+tripID+":"+stopRef, "trip-pickup:"+tripID, "trip:"+tripID, mission.Version); err != nil {
				return err
			}
			if err = r.emitStopEvent(ctx, tx, mission.ID, mission.Ref, stopRef, "PICKED_UP", "CONSUMED", mission.Version, now); err != nil {
				return err
			}
			if err = r.emitParcelEvent(ctx, tx, mission.ID, mission.Ref, stopRef, "PICKED_UP", mission.Version, now); err != nil {
				return err
			}
		}
		if _, err = tx.Exec(ctx, `INSERT INTO commerce_mission_carrier_history(commerce_mission_id,provider_id,trip_id,custody_started_at,source_version)
			SELECT id,current_provider_id,trip_id,$2,$3 FROM commerce_missions m WHERE id=$1::uuid
			AND current_provider_id IS NOT NULL AND trip_id IS NOT NULL
			AND NOT EXISTS (SELECT 1 FROM commerce_mission_carrier_history h WHERE h.commerce_mission_id=m.id AND h.custody_ended_at IS NULL)`,
			mission.ID, now, mission.Version); err != nil {
			return err
		}
	}
	if mission.State == "IN_TRANSIT" {
		return nil
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_mission_parcels SET status='IN_TRANSIT',updated_at=$2
		WHERE commerce_mission_id=$1::uuid AND status='PICKED_UP'`, mission.ID, now); err != nil {
		return err
	}
	mission.Version++
	if _, err = tx.Exec(ctx, `UPDATE commerce_missions SET runtime_state='IN_TRANSIT',queue_state='ASSIGNED',source_version=$2,updated_at=$3
		WHERE id=$1::uuid`, mission.ID, mission.Version, now); err != nil {
		return err
	}
	mission.State = "IN_TRANSIT"
	return r.emitRuntimeEventTx(ctx, tx, mission.ID, mission.Ref, "IN_TRANSIT", "ASSIGNED", "", mission.Version, now)
}
