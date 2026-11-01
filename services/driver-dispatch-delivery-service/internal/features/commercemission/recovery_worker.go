package commercemission

import (
	"context"
	"errors"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
)

type runtimeFact struct {
	MissionID         string
	MissionRef        string
	BookingID         string
	State             string
	QueueState        string
	Version           int64
	AssignmentAttempt int
	PromisedBy        time.Time
	BroadcastStatus   string
	ProviderID        string
	TripID            string
	TripStatus        string
	NextRetryAt       *time.Time
	CreatedAt         time.Time
	SearchDeadlineAt  *time.Time
	EverAssigned      bool

	// MissionTripID and MissionProviderID are what the mission itself
	// records, as opposed to TripID/ProviderID which come from the live
	// booking. Comparing the two is how the worker tells an assignment it
	// still has to make from one it already made.
	MissionTripID     string
	MissionProviderID string
	ReplacementState  string
}

const (
	DefaultFirstSearchWindow       = 5 * time.Minute
	DefaultReplacementSearchWindow = 10 * time.Minute
	DefaultPriorityRadiusKM        = 10.0

	reasonNoProviderRetry = "NO_PROVIDER_RETRY"

	ReasonNoProviderFound     = "NO_PROVIDER_FOUND"
	ReasonReplacementNotFound = "REPLACEMENT_NOT_FOUND"
)

type searchAction int

const (
	searchNone searchAction = iota
	searchStampDeadline
	searchExpire
)

// searchingStates are the runtime states in which the mission is waiting for
// a provider to accept.
var searchingStates = map[string]bool{"SEARCHING": true, "QUEUED": true, "RETRYING": true, "REPLACEMENT_REQUIRED": true}

// expirableStates are the searching states a search window may give up.
// REPLACEMENT_REQUIRED is excluded because a provider still holds the goods.
var expirableStates = map[string]bool{"SEARCHING": true, "QUEUED": true, "RETRYING": true}

// evaluateSearch decides whether an unassigned mission's search window must be
// opened or has run out. A first search is measured from creation; a
// replacement search from when the worker first sees the provider gone.
func evaluateSearch(f runtimeFact, now time.Time, first, replacement time.Duration) (searchAction, time.Time, string) {
	if !expirableStates[f.State] || f.BroadcastStatus == "accepted" {
		return searchNone, time.Time{}, ""
	}
	reason := ReasonNoProviderFound
	if f.EverAssigned {
		reason = ReasonReplacementNotFound
	}
	if f.SearchDeadlineAt == nil {
		if f.EverAssigned {
			return searchStampDeadline, now.Add(replacement), reason
		}
		return searchStampDeadline, f.CreatedAt.Add(first), reason
	}
	if !f.SearchDeadlineAt.After(now) {
		return searchExpire, *f.SearchDeadlineAt, reason
	}
	return searchNone, *f.SearchDeadlineAt, reason
}

// WithSearchWindows overrides how long a mission may search for its first
// provider and for a replacement. Non-positive values keep the defaults.
func (s *MultiStopMissionService) WithSearchWindows(first, replacement time.Duration) *MultiStopMissionService {
	if s == nil {
		return s
	}
	if first > 0 {
		s.firstSearchWindow = first
	}
	if replacement > 0 {
		s.replacementSearchWindow = replacement
	}
	return s
}

// WithPriorityRadius sets how wide a replacement search starts. Non-positive
// values keep the default.
func (s *MultiStopMissionService) WithPriorityRadius(km float64) *MultiStopMissionService {
	if s != nil && km > 0 {
		s.priorityRadiusKM = km
	}
	return s
}

// WithBroadcastCanceller lets an expired search withdraw its live offer so no
// provider can accept a mission that has already been given up.
func (s *MultiStopMissionService) WithBroadcastCanceller(canceller BroadcastCanceller) *MultiStopMissionService {
	if s != nil {
		s.canceller = canceller
	}
	return s
}

type BroadcastCanceller interface {
	CancelBroadcastForBooking(ctx context.Context, bookingID string) error
}

func (s *MultiStopMissionService) RunRecoveryWorker(ctx context.Context, interval time.Duration) {
	if interval <= 0 {
		interval = 10 * time.Second
	}
	s.runRecoveryPass(ctx)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			s.runRecoveryPass(ctx)
		}
	}
}

func (s *MultiStopMissionService) runRecoveryPass(ctx context.Context) {
	repo, ok := s.store.(*Repository)
	if !ok {
		return
	}
	facts, err := repo.ListRuntimeFacts(ctx)
	if err != nil {
		if ctx.Err() == nil {
			log.Printf("commerce mission recovery: list failed: %v", err)
		}
		return
	}
	now := s.now().UTC()
	for _, fact := range facts {
		if ctx.Err() != nil {
			return
		}
		if fact.TripStatus == "completed" && fact.ReplacementState != "NONE" {
			if err = repo.ReconcileCompleted(ctx, fact, now); err != nil && ctx.Err() == nil {
				log.Printf("commerce mission recovery: completion reconcile mission_ref=%s: %v", fact.MissionRef, err)
			}
			continue
		}
		if fact.TripID != "" && fact.ReplacementState == "NONE" && tripProgressStage(fact.TripStatus) > tripStageNone {
			// The rider trip is the source of truth for how far an ordinary
			// (non-replacement) mission has got. This catches the mission up
			// if the immediate sync from the trip endpoint was lost.
			if err = repo.syncCommerceTrip(ctx, fact.TripID, now); err != nil && ctx.Err() == nil {
				log.Printf("commerce mission recovery: trip progress mission_ref=%s: %v", fact.MissionRef, err)
			}
			continue
		}
		if fact.BroadcastStatus == "accepted" && fact.ProviderID != "" {
			if err = repo.ReconcileAssigned(ctx, fact, now); err != nil && ctx.Err() == nil {
				log.Printf("commerce mission recovery: assignment reconcile mission_ref=%s: %v", fact.MissionRef, err)
			}
			continue
		}
		if s.enforceSearchWindow(ctx, repo, fact, now) {
			continue
		}
		if fact.BroadcastStatus == "no_provider_found" {
			if !fact.PromisedBy.IsZero() && !fact.PromisedBy.After(now) {
				if err = repo.MarkQueueExhausted(ctx, fact, now); err != nil && ctx.Err() == nil {
					log.Printf("commerce mission recovery: expiry mission_ref=%s: %v", fact.MissionRef, err)
				}
				continue
			}
			if fact.NextRetryAt == nil {
				_ = repo.ScheduleQueueRetry(ctx, fact, now.Add(queueBackoff(fact.AssignmentAttempt)), now)
				continue
			}
			if !fact.NextRetryAt.After(now) {
				op := fmt.Sprintf("queue-retry:%s:%d", fact.MissionRef, fact.AssignmentAttempt+1)
				_, err = s.ReplaceProvider(ctx, dispatchcommerce.SignatureCaller, fact.MissionRef, dispatchcommerce.CommandRequest{OperationRef: op, ExpectedVersion: fact.Version, ReasonCode: reasonNoProviderRetry})
				if err != nil && ctx.Err() == nil {
					log.Printf("commerce mission recovery: retry mission_ref=%s: %v", fact.MissionRef, err)
				}
			}
		}
	}
}

// enforceSearchWindow reports whether it fully handled the fact.
func (s *MultiStopMissionService) enforceSearchWindow(ctx context.Context, repo *Repository, fact runtimeFact, now time.Time) bool {
	first, replacement := s.firstSearchWindow, s.replacementSearchWindow
	if first <= 0 {
		first = DefaultFirstSearchWindow
	}
	if replacement <= 0 {
		replacement = DefaultReplacementSearchWindow
	}
	action, deadline, reason := evaluateSearch(fact, now, first, replacement)
	switch action {
	case searchStampDeadline:
		if err := repo.SetSearchDeadline(ctx, fact.MissionID, deadline); err != nil && ctx.Err() == nil {
			log.Printf("commerce mission recovery: search deadline mission_ref=%s: %v", fact.MissionRef, err)
		}
		return false
	case searchExpire:
		// Withdraw the offer first. If a provider accepted in the meantime the
		// broadcast stays accepted and the next pass assigns them instead.
		if s.canceller != nil {
			if err := s.canceller.CancelBroadcastForBooking(ctx, fact.BookingID); err != nil {
				if ctx.Err() == nil {
					log.Printf("commerce mission recovery: withdraw offer mission_ref=%s: %v", fact.MissionRef, err)
				}
				return true
			}
		}
		if err := repo.MarkSearchExpired(ctx, fact.MissionID, fact.MissionRef, reason, now); err != nil && ctx.Err() == nil {
			log.Printf("commerce mission recovery: search expiry mission_ref=%s: %v", fact.MissionRef, err)
		}
		return true
	}
	return false
}

func queueBackoff(attempt int) time.Duration {
	delay := 30 * time.Second
	for i := 1; i < attempt && delay < 5*time.Minute; i++ {
		delay *= 2
	}
	if delay > 5*time.Minute {
		delay = 5 * time.Minute
	}
	return delay
}

func (r *Repository) ListRuntimeFacts(ctx context.Context) ([]runtimeFact, error) {
	rows, err := r.db.Query(ctx, `SELECT m.id::text,m.canonical_ref,m.booking_id::text,m.runtime_state,m.queue_state,m.source_version,m.assignment_attempt,COALESCE(m.promised_by,'epoch'::timestamptz),COALESCE(b.status,''),COALESCE(b.accepted_by_provider_id::text,''),COALESCE(t.id::text,''),COALESCE(t.status,''),m.next_retry_at,m.created_at,m.search_deadline_at,m.ever_assigned,COALESCE(m.trip_id::text,''),COALESCE(m.current_provider_id::text,''),m.replacement_state FROM commerce_missions m LEFT JOIN request_broadcasts b ON b.booking_id=m.booking_id LEFT JOIN trips t ON t.booking_id=m.booking_id WHERE m.plan_version>0 AND m.runtime_state NOT IN ('COMPLETED','CANCELLED','EXHAUSTED') ORDER BY m.created_at LIMIT 100`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var facts []runtimeFact
	for rows.Next() {
		var fact runtimeFact
		if err = rows.Scan(&fact.MissionID, &fact.MissionRef, &fact.BookingID, &fact.State, &fact.QueueState, &fact.Version, &fact.AssignmentAttempt, &fact.PromisedBy, &fact.BroadcastStatus, &fact.ProviderID, &fact.TripID, &fact.TripStatus, &fact.NextRetryAt, &fact.CreatedAt, &fact.SearchDeadlineAt, &fact.EverAssigned, &fact.MissionTripID, &fact.MissionProviderID, &fact.ReplacementState); err != nil {
			return nil, err
		}
		facts = append(facts, fact)
	}
	return facts, rows.Err()
}

func (r *Repository) ReconcileAssigned(ctx context.Context, fact runtimeFact, now time.Time) error {
	if fact.State == "ASSIGNED" && fact.TripID != "" {
		return nil
	}
	if assignmentAlreadyRecorded(fact) {
		// Re-recording the same rider on every pass bumped the version and
		// re-sent PROVIDER_ASSIGNED to Vendor every ten seconds, forever.
		return nil
	}
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var currentVersion int64
	var currentState, replacementState string
	if err = tx.QueryRow(ctx, `SELECT source_version,runtime_state,replacement_state FROM commerce_missions WHERE id=$1::uuid FOR UPDATE`, fact.MissionID).Scan(&currentVersion, &currentState, &replacementState); err != nil {
		return err
	}
	if currentState == "CANCELLED" || currentState == "COMPLETED" {
		return nil
	}
	version := currentVersion + 1
	if replacementState == "MATCHING" || replacementState == "REQUIRED" {
		var currentProvider string
		if err = tx.QueryRow(ctx, `SELECT COALESCE(current_provider_id::text,'') FROM commerce_missions WHERE id=$1::uuid`, fact.MissionID).Scan(&currentProvider); err != nil {
			return err
		}
		if err = r.assignCustodyReplacementTx(ctx, tx, fact.MissionID, currentProvider, fact.ProviderID, "reconcile:"+fact.MissionRef+":"+fact.ProviderID, now); err != nil {
			return err
		}
		if _, err = tx.Exec(ctx, `UPDATE commerce_missions SET replacement_provider_id=$2::uuid,replacement_trip_id=NULLIF($3,'')::uuid,replacement_state='ASSIGNED',runtime_state='TRANSFER_PENDING',queue_state='ASSIGNED',search_deadline_at=NULL,ever_assigned=true,source_version=$4,updated_at=$5 WHERE id=$1::uuid`, fact.MissionID, fact.ProviderID, fact.TripID, version, now); err != nil {
			return err
		}
		if _, err = tx.Exec(ctx, `UPDATE commerce_mission_assignment_attempts SET trip_id=NULLIF($2,'')::uuid,provider_id=$3::uuid,state='REPLACEMENT_ASSIGNED' WHERE commerce_mission_id=$1::uuid AND booking_id=$4::uuid`, fact.MissionID, fact.TripID, fact.ProviderID, fact.BookingID); err != nil {
			return err
		}
		return r.emitRuntimeEvent(ctx, tx, fact.MissionID, fact.MissionRef, "TRANSFER_PENDING", "ASSIGNED", "PROVIDER_TRANSFER_REQUIRED", version, now, func() error { return tx.Commit(ctx) })
	}
	if replacementState != "NONE" {
		return nil
	}
	state := "ASSIGNED"
	if fact.TripStatus == "in_progress" || fact.TripStatus == "proof_submitted" {
		state = "IN_TRANSIT"
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_missions SET trip_id=NULLIF($2,'')::uuid,current_provider_id=$3::uuid,runtime_state=$4,queue_state='ASSIGNED',search_deadline_at=NULL,ever_assigned=true,source_version=$5,reason_code='',updated_at=$6 WHERE id=$1::uuid`, fact.MissionID, fact.TripID, fact.ProviderID, state, version, now); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_mission_assignment_attempts SET trip_id=NULLIF($2,'')::uuid,provider_id=$3::uuid,state='ASSIGNED' WHERE commerce_mission_id=$1::uuid AND booking_id=$4::uuid`, fact.MissionID, fact.TripID, fact.ProviderID, fact.BookingID); err != nil {
		return err
	}
	return r.emitRuntimeEvent(ctx, tx, fact.MissionID, fact.MissionRef, state, "ASSIGNED", "", version, now, func() error { return tx.Commit(ctx) })
}

// assignmentAlreadyRecorded reports whether the mission already names the
// accepted rider and has moved past searching, so there is nothing to assign.
func assignmentAlreadyRecorded(fact runtimeFact) bool {
	if fact.ReplacementState != "" && fact.ReplacementState != "NONE" {
		return false
	}
	return !searchingStates[fact.State] && fact.MissionProviderID != "" &&
		fact.MissionProviderID == fact.ProviderID && fact.MissionTripID == fact.TripID
}

func (r *Repository) ReconcileCompleted(ctx context.Context, fact runtimeFact, now time.Time) error {
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var version int64
	var state, replacementState, activeTrip string
	if err = tx.QueryRow(ctx, `SELECT source_version,runtime_state,replacement_state,COALESCE(trip_id::text,'') FROM commerce_missions WHERE id=$1::uuid FOR UPDATE`, fact.MissionID).Scan(&version, &state, &replacementState, &activeTrip); err != nil {
		return err
	}
	if replacementState != "NONE" || (activeTrip != "" && fact.TripID != activeTrip) {
		return nil
	}
	if state == "COMPLETED" {
		return nil
	}
	var incomplete int
	if err = tx.QueryRow(ctx, `SELECT
		(SELECT count(*) FROM commerce_mission_stops WHERE commerce_mission_id=$1::uuid AND status NOT IN ('PICKED_UP','SKIPPED','RETURNED')) +
		(SELECT count(*) FROM commerce_mission_parcels WHERE commerce_mission_id=$1::uuid AND status NOT IN ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED'))`, fact.MissionID).Scan(&incomplete); err != nil {
		return err
	}
	if incomplete != 0 {
		return apperrors.New(409, "MISSION_COMPLETION_EVIDENCE_INCOMPLETE", "Mission cannot complete while a stop or parcel is outside a terminal delivery path.", nil)
	}
	version++
	// Custody accounts for every required manifest before the mission may
	// complete. An unaccounted manifest refuses completion rather than
	// recording a delivery nobody can evidence.
	if err = r.deliverCustodyTx(ctx, tx, fact.MissionID, fact.ProviderID, "complete:"+fact.MissionRef, version); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_missions SET runtime_state='COMPLETED',queue_state='COMPLETED',source_version=$2,completed_at=$3,updated_at=$3 WHERE id=$1::uuid`, fact.MissionID, version, now); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_mission_parcels SET status='DELIVERED',custodian_type='RECEIVER',delivered_at=$2,updated_at=$2 WHERE commerce_mission_id=$1::uuid AND status IN ('PICKED_UP','IN_TRANSIT')`, fact.MissionID, now); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_mission_carrier_history SET custody_ended_at=$2,end_reason='DELIVERED',source_version=$3
		WHERE commerce_mission_id=$1::uuid AND custody_ended_at IS NULL`, fact.MissionID, now, version); err != nil {
		return err
	}
	if err = r.emitParcelEvent(ctx, tx, fact.MissionID, fact.MissionRef, "", "DELIVERED", version, now); err != nil {
		return err
	}
	return r.emitRuntimeEvent(ctx, tx, fact.MissionID, fact.MissionRef, "COMPLETED", "COMPLETED", "", version, now, func() error { return tx.Commit(ctx) })
}

func (r *Repository) ScheduleQueueRetry(ctx context.Context, fact runtimeFact, next, now time.Time) error {
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var version int64
	err = tx.QueryRow(ctx, `UPDATE commerce_missions SET runtime_state='QUEUED',queue_state='QUEUED',reason_code='NO_PROVIDER_QUEUED',next_retry_at=$2,source_version=source_version+1,updated_at=$3 WHERE id=$1::uuid AND booking_id=$4::uuid AND runtime_state NOT IN ('COMPLETED','CANCELLED','EXHAUSTED') RETURNING source_version`, fact.MissionID, next, now, fact.BookingID).Scan(&version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return r.emitRuntimeEvent(ctx, tx, fact.MissionID, fact.MissionRef,
		"QUEUED", "QUEUED", "NO_PROVIDER_QUEUED", version, now,
		func() error { return tx.Commit(ctx) })
}

func (r *Repository) MarkQueueExhausted(ctx context.Context, fact runtimeFact, now time.Time) error {
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var version int64
	err = tx.QueryRow(ctx, `UPDATE commerce_missions SET runtime_state='EXHAUSTED',queue_state='EXHAUSTED',reason_code='SLA_EXHAUSTED',source_version=source_version+1,updated_at=$2 WHERE id=$1::uuid AND runtime_state NOT IN ('COMPLETED','CANCELLED','EXHAUSTED') RETURNING source_version`, fact.MissionID, now).Scan(&version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return r.emitRuntimeEvent(ctx, tx, fact.MissionID, fact.MissionRef,
		"EXHAUSTED", "EXHAUSTED", "SLA_EXHAUSTED", version, now,
		func() error { return tx.Commit(ctx) })
}

func (r *Repository) SetSearchDeadline(ctx context.Context, missionID string, deadline time.Time) error {
	_, err := r.db.Exec(ctx, `UPDATE commerce_missions SET search_deadline_at=$2 WHERE id=$1::uuid AND search_deadline_at IS NULL`, missionID, deadline)
	return err
}

// MarkSearchExpired gives the mission up only if it is still unassigned and
// its broadcast was not accepted after the offer was withdrawn.
func (r *Repository) MarkSearchExpired(ctx context.Context, missionID, missionRef, reason string, now time.Time) error {
	tx, err := r.db.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var version int64
	err = tx.QueryRow(ctx, `UPDATE commerce_missions m SET runtime_state='EXHAUSTED',queue_state='EXHAUSTED',reason_code=$2,
		search_deadline_at=NULL,source_version=m.source_version+1,updated_at=$3
		WHERE m.id=$1::uuid AND m.runtime_state IN ('SEARCHING','QUEUED','RETRYING')
			AND NOT EXISTS (SELECT 1 FROM request_broadcasts b WHERE b.booking_id=m.booking_id AND b.status='accepted')
		RETURNING m.source_version`, missionID, reason, now).Scan(&version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return r.emitRuntimeEvent(ctx, tx, missionID, missionRef,
		"EXHAUSTED", "EXHAUSTED", reason, version, now,
		func() error { return tx.Commit(ctx) })
}

func (r *Repository) emitRuntimeEvent(ctx context.Context, tx pgx.Tx,
	missionID, missionRef, state, queue, reason string, version int64,
	now time.Time, commit func() error) error {
	if err := r.emitRuntimeEventTx(ctx, tx, missionID, missionRef, state, queue, reason, version, now); err != nil {
		return err
	}
	return commit()
}

// emitRuntimeEventTx writes the mission-changed fact to the Vendor outbox in
// the caller's transaction. While a rider holds the mission it carries the
// rider's customer-safe display (first name, masked contact, vehicle) so the
// customer can see who is coming without Vendor ever reading Dispatch data.
func (r *Repository) emitRuntimeEventTx(ctx context.Context, tx pgx.Tx,
	missionID, missionRef, state, queue, reason string, version int64,
	now time.Time) error {
	if r.events != nil {
		var operationRef, missionSlotRef, providerRef string
		var planVersion int64
		if err := tx.QueryRow(ctx, `SELECT operation_ref,mission_slot_ref,plan_version,
			COALESCE(replacement_provider_id::text,current_provider_id::text,'')
			FROM commerce_missions WHERE id=$1::uuid`, missionID).Scan(&operationRef, &missionSlotRef, &planVersion, &providerRef); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT parcel_ref FROM commerce_mission_parcels WHERE commerce_mission_id=$1::uuid ORDER BY parcel_ref`, missionID)
		if err != nil {
			return err
		}
		var refs []string
		for rows.Next() {
			var ref string
			if err = rows.Scan(&ref); err != nil {
				rows.Close()
				return err
			}
			refs = append(refs, ref)
		}
		rows.Close()
		payload := map[string]any{
			"missionRef": missionRef, "operationRef": operationRef,
			"missionSlotRef": missionSlotRef, "state": state, "queueState": queue,
			"reasonCode": reason, "parcelRefs": refs,
			"providerRef": providerRef, "planVersion": planVersion,
			"sourceVersion": version, "occurredAt": now,
		}
		if providerRef != "" && riderDisplayStates[state] {
			display, err := riderDisplayTx(ctx, tx, providerRef)
			if err != nil {
				return err
			}
			for key, value := range display {
				payload[key] = value
			}
		}
		if err = r.events.EmitTarget(ctx, tx, vendorServiceTarget,
			"commerce.mission.changed.v1", "COMMERCE_MISSION", missionRef,
			version, "", "", payload); err != nil {
			return err
		}
	}
	return nil
}

var _ = strings.TrimSpace
