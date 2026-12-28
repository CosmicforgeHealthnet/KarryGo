package fulfilmentgroup

import (
	"context"
	"math"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/production"
	"github.com/gin-gonic/gin"
)

// RiderPosition is where a vendor's own rider is right now, sent by the rider
// app while they are on a delivery. Only the latest position is kept.
type RiderPosition struct {
	Latitude  float64  `json:"latitude"`
	Longitude float64  `json:"longitude"`
	AccuracyM *float64 `json:"accuracy_m,omitempty"`
	Heading   *float64 `json:"heading,omitempty"`
}

func (p RiderPosition) valid() bool {
	finite := func(v float64) bool { return !math.IsNaN(v) && !math.IsInf(v, 0) }
	if !finite(p.Latitude) || !finite(p.Longitude) ||
		p.Latitude < -90 || p.Latitude > 90 || p.Longitude < -180 || p.Longitude > 180 ||
		(p.Latitude == 0 && p.Longitude == 0) {
		return false
	}
	if p.AccuracyM != nil && (!finite(*p.AccuracyM) || *p.AccuracyM < 0 || *p.AccuracyM > 100000) {
		return false
	}
	if p.Heading != nil && (!finite(*p.Heading) || *p.Heading < 0 || *p.Heading > 360) {
		return false
	}
	return true
}

// riderMoving is every stage in which the rider is out on the road.
func riderMoving(stage VendorMissionStage) bool {
	switch stage {
	case StageAcknowledged, StageEnRoutePickup, StageArrivedPickup, StageInCustody,
		StageEnRouteReceiver, StageArrivedReceiver, StageReturning:
		return true
	}
	return false
}

// ReportRiderLocation keeps the assigned rider's latest position so the
// customer can follow the delivery on a map.
func (s *Service) ReportRiderLocation(ctx context.Context, actor production.Actor, missionID string, position RiderPosition) error {
	if err := s.guard(); err != nil {
		return err
	}
	if !position.valid() {
		return ErrInvalid
	}
	runtime, err := s.riderMission(ctx, actor, missionID)
	if err != nil {
		return err
	}
	if !riderMoving(runtime.Stage) {
		return ErrConflict
	}
	return s.store.saveRiderPosition(ctx, runtime.Mission.ID, actor.VendorID, actor.StaffID, position, s.now().UTC())
}

func (s *Store) saveRiderPosition(ctx context.Context, missionID, businessID, staffID string, p RiderPosition, at time.Time) error {
	_, err := s.db.Exec(ctx, `INSERT INTO commerce_vendor_rider_positions
		(vendor_mission_id, business_id, staff_id, latitude, longitude, accuracy_m, heading, recorded_at)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
		ON CONFLICT (vendor_mission_id) DO UPDATE SET staff_id=EXCLUDED.staff_id,
		  latitude=EXCLUDED.latitude, longitude=EXCLUDED.longitude, accuracy_m=EXCLUDED.accuracy_m,
		  heading=EXCLUDED.heading, recorded_at=EXCLUDED.recorded_at`,
		missionID, businessID, staffID, p.Latitude, p.Longitude, p.AccuracyM, p.Heading, at)
	return err
}

// reportRiderLocation: the rider app sends its position every few seconds.
// No idempotency key: each report simply replaces the last one.
func (h *Handler) reportRiderLocation(c *gin.Context) {
	actor, okActor := h.actor(c)
	if !okActor {
		unauthorized(c)
		return
	}
	var request RiderPosition
	if err := strictJSON(c, &request); err != nil {
		respondError(c, err)
		return
	}
	if err := h.service.ReportRiderLocation(c, actor, c.Param("missionId"), request); err != nil {
		respondError(c, err)
		return
	}
	ok(c, gin.H{"recorded": true})
}
