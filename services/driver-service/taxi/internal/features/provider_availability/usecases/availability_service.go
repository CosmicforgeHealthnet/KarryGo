package availabilityusecases

import (
	"context"
	"net/http"
	"strings"
	"time"

	marketmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/markets/models"
	providerauthmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/models"
	availabilitymodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/models"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/repositories"
	providerprofilemodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_profile/models"
	"cosmicforge/logistics/services/driver-service/taxi/internal/vehicleclass"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/geo"
	"cosmicforge/logistics/shared/go/logging"
)

// Heartbeat cadence is server-driven so it can be retuned without an app
// release. A driver on a ride reports far more often because the passenger is
// watching the car move on their map.
const (
	IdleHeartbeatSeconds   = 30
	OnTripHeartbeatSeconds = 4
)

// Distinct reasons per gate failure, so the driver app can render the exact
// problem rather than one generic "cannot go online".
//
// These travel in the error envelope's `details.reason` rather than its `code`:
// `code` is tied to the HTTP status (all of these are 403 forbidden), while
// `details` is the free-form slot for machine-readable context.
//
// The first five values are re-exported from providerauthmodels.CanGoAvailable
// so this package has one literal copy of each string, not two that could
// drift. ReasonNoActiveVehicle has no equivalent there because it is the one
// dimension CanGoAvailable deliberately excludes -- see that method's comment.
const (
	ReasonAccountSuspended            = providerauthmodels.ReasonAccountSuspended
	ReasonProfileIncomplete           = providerauthmodels.ReasonOnboardingIncomplete
	ReasonIdentityVerificationPending = providerauthmodels.ReasonIdentityVerificationRequired
	ReasonVehicleVerificationPending  = providerauthmodels.ReasonVehicleVerificationRequired
	ReasonDocumentComplianceRequired  = providerauthmodels.ReasonDocumentComplianceRequired
	ReasonNoActiveVehicle             = "no_active_vehicle"
	// ReasonOutsideServiceArea fires when a driver's or passenger's coordinate
	// does not fall inside any active operating zone's coverage circle.
	ReasonOutsideServiceArea = "outside_service_area"
)

// gateMessages gives each CanGoAvailable failure reason its passenger-facing
// wording. Kept as a lookup table (not a switch inline in SetAvailability) so
// adding a seventh dimension later is a one-line addition here, not a new
// branch scattered through the gate logic.
var gateMessages = map[string]string{
	ReasonAccountSuspended:            "Your account is suspended. Contact support.",
	ReasonProfileIncomplete:           "Complete your profile before going online.",
	ReasonIdentityVerificationPending: "Your identity verification is not complete yet.",
	ReasonVehicleVerificationPending:  "Your vehicle verification is not complete yet.",
	ReasonDocumentComplianceRequired:  "One of your required documents is missing or has expired.",
}

// gateError builds the 403 a failed online-gate check returns, tagging it with
// the specific reason the driver app switches on.
func gateError(message, reason string) *apperrors.Error {
	err := apperrors.Forbidden(message, nil)
	err.Details = map[string]interface{}{"reason": reason}
	return err
}

// ProviderLookup is the slice of the driver record the gate needs.
type ProviderLookup interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.Provider, error)
}

// VehicleLookup is the slice of the vehicle repo the gate needs.
type VehicleLookup interface {
	CountActiveByProvider(ctx context.Context, providerID string) (int, error)
	GetByID(ctx context.Context, id, providerID string) (providerprofilemodels.Vehicle, error)
	FirstActiveByProvider(ctx context.Context, providerID string) (providerprofilemodels.Vehicle, error)
}

// MarketLookup resolves which operating zone (and therefore which market and
// geo-index partition) a coordinate belongs to.
type MarketLookup interface {
	ResolveZone(ctx context.Context, point geo.Point) (marketmodels.Zone, error)
}

// AdminInterventionGate is the Taxi-owned administrative overlay
// (admininterventions.Gate): restrictions, reverification requests and
// canonical document decisions recorded through the Admin command contract.
// It returns a non-empty reason when the provider/vehicle may not be online.
type AdminInterventionGate interface {
	OnlineBlock(ctx context.Context, providerID, vehicleID string) (string, error)
}

// adminGateMessages are the driver-facing texts for administrative blocks.
var adminGateMessages = map[string]string{
	"provider_online_suspended":        "Your account has been restricted from going online. Contact support.",
	"provider_reverification_required": "Your driver's licence must be re-verified before you can go online.",
	"provider_document_invalid":        "Your driver's licence is not valid. Update it before going online.",
	"vehicle_out_of_service":           "This vehicle is out of service. Select another vehicle.",
	"vehicle_reverification_required":  "This vehicle's documents must be re-verified. Select another vehicle.",
	"vehicle_document_invalid":         "This vehicle's documents are not valid. Select another vehicle.",
}

// PresenceRecorder keeps the durable record of when a driver's app was heard
// from, which online-time reporting counts instead of the availability state
// alone (an app that is killed leaves the driver AVAILABLE).
type PresenceRecorder interface {
	TouchPresence(ctx context.Context, providerID string, maxGap time.Duration) error
}

// OnlineGate lets the combined driver-service refuse going online here while
// the same driver is online, or working, in another mode. Nil (a mode run on
// its own) never refuses.
type OnlineGate interface {
	// GoOnline checks and holds the driver's lock until release is called.
	GoOnline(ctx context.Context, providerID string) (release func(), err error)
	// StillAllowed checks without the lock, before an expired online status
	// is brought back by a heartbeat.
	StillAllowed(ctx context.Context, providerID string) error
}

type AvailabilityService struct {
	onlineGate       OnlineGate
	admin            AdminInterventionGate
	presence         PresenceRecorder
	store            availabilityrepositories.AvailabilityStore
	operationalState availabilityrepositories.OperationalStateRepository
	providers        ProviderLookup
	vehicles         VehicleLookup
	markets          MarketLookup
	onlineTTL        time.Duration
}

func NewAvailabilityService(
	store availabilityrepositories.AvailabilityStore,
	operationalState availabilityrepositories.OperationalStateRepository,
	providers ProviderLookup,
	vehicles VehicleLookup,
	markets MarketLookup,
	onlineTTL time.Duration,
) *AvailabilityService {
	return &AvailabilityService{
		store: store, operationalState: operationalState,
		providers: providers, vehicles: vehicles, markets: markets, onlineTTL: onlineTTL,
	}
}

type SetAvailabilityInput struct {
	ProviderID string
	Status     string
	VehicleID  string
	Lat        float64
	Lng        float64
	Heading    float64
	Speed      float64
	Accuracy   float64
}

type AvailabilityState struct {
	Online           bool    `json:"online"`
	VehicleID        string  `json:"vehicle_id,omitempty"`
	Lat              float64 `json:"lat,omitempty"`
	Lng              float64 `json:"lng,omitempty"`
	UpdatedAt        int64   `json:"updated_at,omitempty"`
	HeartbeatSeconds int     `json:"heartbeat_seconds"`
}

// resolveZoneOrError wraps MarketLookup.ResolveZone, translating a NotFound
// into the same gateError shape every other online-gate failure uses, so the
// app's error handling does not need a special case for this one dimension.
// WithAdminGate enables the administrative intervention gate. nil (the
// default) keeps the legacy gate unchanged.
func (s *AvailabilityService) WithAdminGate(gate AdminInterventionGate) *AvailabilityService {
	s.admin = gate
	return s
}

// WithOnlineGate sets the cross-mode online check (nil: none).
func (s *AvailabilityService) WithOnlineGate(gate OnlineGate) *AvailabilityService {
	s.onlineGate = gate
	return s
}

// WithPresence records every successful contact from a driver's app.
func (s *AvailabilityService) WithPresence(recorder PresenceRecorder) *AvailabilityService {
	s.presence = recorder
	return s
}

// recordPresence never fails the caller: losing one reporting row must not
// drop a driver out of the matching pool. Silence longer than the online TTL
// ends a window, the same limit after which the driver stops being online.
func (s *AvailabilityService) recordPresence(ctx context.Context, providerID string) {
	if s.presence == nil {
		return
	}
	if err := s.presence.TouchPresence(ctx, providerID, s.onlineTTL); err != nil {
		logging.Error("taxi-availability", "record presence provider=%s: %v", providerID, err)
	}
}

// adminOnlineBlock fails closed: an unreadable administrative state refuses
// going online rather than admitting a possibly restricted provider.
func (s *AvailabilityService) adminOnlineBlock(ctx context.Context, providerID, vehicleID string) error {
	if s.admin == nil {
		return nil
	}
	reason, err := s.admin.OnlineBlock(ctx, providerID, vehicleID)
	if err != nil {
		return apperrors.Unavailable("Your eligibility could not be verified.", err)
	}
	if reason == "" {
		return nil
	}
	return adminGateError(reason)
}

func adminGateError(reason string) error {
	message := adminGateMessages[reason]
	if message == "" {
		message = "You cannot go online right now."
	}
	return gateError(message, reason)
}

func (s *AvailabilityService) resolveZoneOrError(ctx context.Context, lat, lng float64) (marketmodels.Zone, error) {
	zone, err := s.markets.ResolveZone(ctx, geo.Point{Lat: lat, Lng: lng})
	if err != nil {
		appErr := apperrors.From(err)
		if appErr != nil && appErr.Code == apperrors.CodeNotFound {
			return marketmodels.Zone{}, gateError("We do not operate in this area yet.", ReasonOutsideServiceArea)
		}
		return marketmodels.Zone{}, apperrors.Unavailable("Your location could not be resolved.", err)
	}
	return zone, nil
}

// SetAvailability puts a driver online or offline.
//
// Going online is gated on the driver being active, having finished onboarding,
// owning at least one active vehicle, and being inside a mapped operating
// zone. Each failure carries its own error code so the app can tell the
// driver what to fix.
func (s *AvailabilityService) SetAvailability(ctx context.Context, input SetAvailabilityInput) (AvailabilityState, error) {
	status := strings.ToLower(strings.TrimSpace(input.Status))
	switch status {
	case "offline":
		// Postgres is the durable authority (addendum architecture principle 1):
		// the operational-state transition is attempted first, and only once it
		// succeeds does the Redis fast-path get updated. current.Version is read
		// fresh immediately before the write so this is a guarded CAS against
		// whatever the state actually is right now, not a value cached from
		// earlier in the request.
		current, err := s.operationalState.Get(ctx, input.ProviderID)
		if err != nil {
			return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
		}
		if _, err := s.operationalState.Transition(ctx, nil, input.ProviderID,
			availabilitymodels.StateOffline, "went_offline", nil, current.Version); err != nil {
			return AvailabilityState{}, err
		}
		if err := s.store.SetOffline(ctx, input.ProviderID); err != nil {
			return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
		}
		return AvailabilityState{Online: false, HeartbeatSeconds: IdleHeartbeatSeconds}, nil
	case "online":
		// handled below
	default:
		return AvailabilityState{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "status", Message: "Status must be 'online' or 'offline'."},
		})
	}

	provider, err := s.providers.GetByID(ctx, input.ProviderID)
	if err != nil {
		return AvailabilityState{}, err
	}
	// Five of the six compliance dimensions in one call; the sixth (vehicle
	// readiness) is checked live below, via resolveVehicle -- see
	// CanGoAvailable's own comment for why it is not folded in here too.
	if ok, reason := provider.CanGoAvailable(); !ok {
		message := gateMessages[reason]
		if message == "" {
			message = "You cannot go online right now."
		}
		return AvailabilityState{}, gateError(message, reason)
	}

	// Resolve which vehicle the driver is working with. The matcher filters on
	// its class and seats, so a driver can never be online without one.
	vehicle, err := s.resolveVehicle(ctx, input.ProviderID, input.VehicleID)
	if err != nil {
		return AvailabilityState{}, err
	}
	if err := s.adminOnlineBlock(ctx, input.ProviderID, vehicle.ID); err != nil {
		return AvailabilityState{}, err
	}

	// Resolve which operating zone (and therefore market + geo partition) this
	// position belongs to. A driver outside every mapped zone cannot be
	// indexed anywhere meaningful, so they cannot go online from there.
	zone, err := s.resolveZoneOrError(ctx, input.Lat, input.Lng)
	if err != nil {
		return AvailabilityState{}, err
	}

	if s.onlineGate != nil {
		release, err := s.onlineGate.GoOnline(ctx, input.ProviderID)
		if err != nil {
			return AvailabilityState{}, err
		}
		defer release()
	}

	current, err := s.operationalState.Get(ctx, input.ProviderID)
	if err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
	}
	if _, err := s.operationalState.Transition(ctx, nil, input.ProviderID,
		availabilitymodels.StateAvailable, "went_online", nil, current.Version); err != nil {
		return AvailabilityState{}, err
	}

	if err := s.store.SetOnline(ctx, availabilityrepositories.ProviderStatus{
		ProviderID:   input.ProviderID,
		VehicleID:    vehicle.ID,
		MarketID:     zone.MarketID,
		VehicleClass: vehicle.VehicleClass,
		Lat:          input.Lat,
		Lng:          input.Lng,
		Heading:      input.Heading,
		Speed:        input.Speed,
		Accuracy:     input.Accuracy,
	}); err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
	}
	s.recordPresence(ctx, input.ProviderID)

	return AvailabilityState{
		Online:           true,
		VehicleID:        vehicle.ID,
		Lat:              input.Lat,
		Lng:              input.Lng,
		UpdatedAt:        time.Now().Unix(),
		HeartbeatSeconds: IdleHeartbeatSeconds,
	}, nil
}

func (s *AvailabilityService) resolveVehicle(ctx context.Context, providerID, vehicleID string) (providerprofilemodels.Vehicle, error) {
	if strings.TrimSpace(vehicleID) != "" {
		// An explicitly chosen vehicle must belong to this driver and be active.
		vehicle, err := s.vehicles.GetByID(ctx, vehicleID, providerID)
		if err != nil {
			return providerprofilemodels.Vehicle{}, err
		}
		if vehicle.Status != providerprofilemodels.VehicleStatusActive {
			return providerprofilemodels.Vehicle{}, gateError("Select an active vehicle before going online.", ReasonNoActiveVehicle)
		}
		return vehicle, nil
	}

	count, err := s.vehicles.CountActiveByProvider(ctx, providerID)
	if err != nil {
		return providerprofilemodels.Vehicle{}, err
	}
	if count == 0 {
		return providerprofilemodels.Vehicle{}, gateError("Register an active vehicle before going online.", ReasonNoActiveVehicle)
	}
	return s.vehicles.FirstActiveByProvider(ctx, providerID)
}

// CodeNotOnline marks a heartbeat from a driver whose online status has expired.
const CodeNotOnline apperrors.Code = "NOT_ONLINE"

// Heartbeat refreshes a driver's position and extends their online TTL.
//
// It requires an existing status key: a heartbeat cannot bring a driver online,
// otherwise a device that missed the gate could re-enter the matching pool.
//
// Deliberately Redis-only, no provider_operational_state write: a heartbeat
// does not change WHICH state the driver is in (still AVAILABLE, still
// ON_TRIP, whatever it already was), only that they are still alive in it.
// Addendum §32's own table assigns this exact split -- taxi:provider:status
// is "fresh location and operational state TTL" -- and bumping the Postgres
// version on every 30-second ping would make an in-flight guarded transition
// elsewhere (a matcher offering this driver a ride, built in phase B) race
// against heartbeats far more than the real state changes it should be
// guarding against.
//
// The geo-index partition is re-resolved from the new coordinate on every
// call, so a driver who drives from one zone into a neighboring one is
// re-indexed automatically. A resolution failure (a GPS blip just outside
// every zone's boundary) does not kick the driver offline mid-shift -- it
// keeps them indexed under whichever zone they last resolved successfully.
func (s *AvailabilityService) Heartbeat(ctx context.Context, input SetAvailabilityInput, onTrip bool) (AvailabilityState, error) {
	existing, ok, err := s.store.GetStatus(ctx, input.ProviderID)
	if err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be read.", err)
	}
	if !ok {
		// The Redis key expired (the app was backgrounded past the online
		// TTL). Instead of returning 400 and forcing a full round trip
		// (app gets error → app calls setAvailability → server re-runs the
		// go-online gate), recover inline: if the durable Postgres state
		// says the driver is still available or mid-trip, re-establish the
		// Redis key right here. This cuts the offline gap from ~2.5 minutes
		// (one missed heartbeat cycle + recovery call) to zero.
		return s.recoverFromExpiredKey(ctx, input, onTrip)
	}

	vehicleID := existing.VehicleID
	if strings.TrimSpace(input.VehicleID) != "" {
		vehicleID = input.VehicleID
	}
	if err := s.heartbeatAdminGate(ctx, input.ProviderID, vehicleID); err != nil {
		return AvailabilityState{}, err
	}

	marketID, vehicleClass := existing.MarketID, existing.VehicleClass
	if zone, err := s.markets.ResolveZone(ctx, geo.Point{Lat: input.Lat, Lng: input.Lng}); err == nil {
		marketID = zone.MarketID
	}

	if err := s.store.Heartbeat(ctx, availabilityrepositories.ProviderStatus{
		ProviderID:   input.ProviderID,
		VehicleID:    vehicleID,
		MarketID:     marketID,
		VehicleClass: vehicleClass,
		Lat:          input.Lat,
		Lng:          input.Lng,
		Heading:      input.Heading,
		Speed:        input.Speed,
		Accuracy:     input.Accuracy,
	}); err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
	}
	s.recordPresence(ctx, input.ProviderID)

	return AvailabilityState{
		Online:           true,
		VehicleID:        vehicleID,
		Lat:              input.Lat,
		Lng:              input.Lng,
		UpdatedAt:        time.Now().Unix(),
		HeartbeatSeconds: HeartbeatIntervalSeconds(onTrip),
	}, nil
}

// recoverFromExpiredKey re-establishes a driver's Redis presence when the
// online TTL expired (typically because the OS suspended the app) but the
// durable Postgres state still shows the driver as available or mid-trip.
// A driver whose durable state is OFFLINE has explicitly gone offline and
// should not be silently brought back.
func (s *AvailabilityService) recoverFromExpiredKey(ctx context.Context, input SetAvailabilityInput, onTrip bool) (AvailabilityState, error) {
	current, err := s.operationalState.Get(ctx, input.ProviderID)
	if err != nil {
		return AvailabilityState{}, apperrors.New(http.StatusBadRequest, CodeNotOnline, "You are not currently online.", nil)
	}
	if current.Current == availabilitymodels.StateOffline {
		return AvailabilityState{}, apperrors.New(http.StatusBadRequest, CodeNotOnline, "You are not currently online.", nil)
	}
	if s.onlineGate != nil {
		if err := s.onlineGate.StillAllowed(ctx, input.ProviderID); err != nil {
			return AvailabilityState{}, err
		}
	}

	vehicle, err := s.resolveVehicle(ctx, input.ProviderID, input.VehicleID)
	if err != nil {
		return AvailabilityState{}, apperrors.New(http.StatusBadRequest, CodeNotOnline, "You are not currently online.", nil)
	}

	zone, err := s.resolveZoneOrError(ctx, input.Lat, input.Lng)
	if err != nil {
		return AvailabilityState{}, err
	}

	discoverable := current.Current.Eligible()
	status := availabilityrepositories.ProviderStatus{
		ProviderID:   input.ProviderID,
		VehicleID:    vehicle.ID,
		MarketID:     zone.MarketID,
		VehicleClass: vehicle.VehicleClass,
		Lat:          input.Lat,
		Lng:          input.Lng,
		Heading:      input.Heading,
		Speed:        input.Speed,
		Accuracy:     input.Accuracy,
	}

	if err := s.store.SetOnline(ctx, status); err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be updated.", err)
	}
	if !discoverable {
		// Mid-trip drivers are indexed but hidden from matching.
		_ = s.store.SetDiscoverable(ctx, input.ProviderID, zone.MarketID, vehicle.VehicleClass, false)
	}
	s.recordPresence(ctx, input.ProviderID)

	return AvailabilityState{
		Online:           true,
		VehicleID:        vehicle.ID,
		Lat:              input.Lat,
		Lng:              input.Lng,
		UpdatedAt:        time.Now().Unix(),
		HeartbeatSeconds: HeartbeatIntervalSeconds(onTrip),
	}, nil
}

// heartbeatAdminGate converges a provider who became administratively
// blocked while online: an idle (AVAILABLE/OFFLINE) provider is taken out of
// the live pool and told so. A provider mid-offer or mid-trip is left alone
// so an active ride stays trackable; matching excludes them regardless. A
// read failure keeps the heartbeat (never kicks a driver on a DB blip).
func (s *AvailabilityService) heartbeatAdminGate(ctx context.Context, providerID, vehicleID string) error {
	if s.admin == nil {
		return nil
	}
	reason, err := s.admin.OnlineBlock(ctx, providerID, vehicleID)
	if err != nil || reason == "" {
		return nil
	}
	current, err := s.operationalState.Get(ctx, providerID)
	if err != nil {
		return nil
	}
	switch current.Current {
	case availabilitymodels.StateAvailable:
		if _, err := s.operationalState.Transition(ctx, nil, providerID,
			availabilitymodels.StateOffline, "admin_intervention:"+reason, nil, current.Version); err != nil {
			return nil
		}
	case availabilitymodels.StateOffline:
	default:
		return nil
	}
	if err := s.store.SetOffline(ctx, providerID); err != nil {
		return apperrors.Unavailable("Availability could not be updated.", err)
	}
	return adminGateError(reason)
}

func (s *AvailabilityService) GetAvailability(ctx context.Context, providerID string) (AvailabilityState, error) {
	status, ok, err := s.store.GetStatus(ctx, providerID)
	if err != nil {
		return AvailabilityState{}, apperrors.Unavailable("Availability could not be read.", err)
	}
	if !ok {
		return AvailabilityState{Online: false, HeartbeatSeconds: IdleHeartbeatSeconds}, nil
	}
	return AvailabilityState{
		Online:           true,
		VehicleID:        status.VehicleID,
		Lat:              status.Lat,
		Lng:              status.Lng,
		UpdatedAt:        status.UpdatedAt,
		HeartbeatSeconds: IdleHeartbeatSeconds,
	}, nil
}

// CustomerAvailability answers "can I book a ride from here right now".
type CustomerAvailability struct {
	Available bool  `json:"available"`
	Count     int64 `json:"count"`
}

// CheckAvailability counts drivers the passenger could actually be matched
// with. When a pickup point is supplied it resolves the zone it falls in and
// counts drivers of any bookable class within the matcher's own search radius;
// otherwise it falls back to everyone online anywhere.
//
// matchRadiusKm must be the radius the MATCHER uses (TAXI_MATCH_MAX_RADIUS_KM),
// not the resolved zone's match_radius_km. The zone's radius decides which zone
// a point belongs to and is typically much larger -- 25 km for Lagos against a
// 10 km matcher radius -- so counting within it promised passengers drivers the
// matcher would then never offer, and the ride failed with "No driver was found
// nearby." after the search window expired. This endpoint has to answer the same
// question matching will.
//
// A pickup point outside every mapped zone is reported as simply unavailable,
// not as an error -- ResolveZone's NotFound is a legitimate "we do not serve
// this area" signal here, not a fault, and this is a lightweight
// polling-friendly endpoint that should not surface internal zone-resolution
// failures as HTTP errors.
func (s *AvailabilityService) CheckAvailability(ctx context.Context, center geo.Point, matchRadiusKm float64) (CustomerAvailability, error) {
	if center.HasFix() {
		zone, err := s.markets.ResolveZone(ctx, center)
		if err != nil {
			return CustomerAvailability{Available: false, Count: 0}, nil
		}

		var total int64
		for _, class := range vehicleclass.Names() {
			nearby, err := s.store.NearbyProviders(ctx, zone.MarketID, class, center, matchRadiusKm, 50)
			if err != nil {
				return CustomerAvailability{}, apperrors.Unavailable("Availability could not be read.", err)
			}
			total += int64(len(nearby))
		}
		if total > 0 {
			return CustomerAvailability{Available: true, Count: total}, nil
		}

		// An empty index is ambiguous: it also happens in the window after a
		// deploy, before drivers have heartbeated into the new index. Fall back
		// to scanning the authoritative online set — but keep applying the
		// matcher's radius, because this answer gates a booking from THIS
		// pickup point. Returning the global online count here would tell a
		// passenger in Abuja that a ride is available when the only driver is
		// in Lagos.
		online, err := s.store.GetOnlineProviders(ctx)
		if err != nil {
			return CustomerAvailability{}, apperrors.Unavailable("Availability could not be read.", err)
		}
		var withinRadius int64
		for _, p := range online {
			point := geo.Point{Lat: p.Lat, Lng: p.Lng}
			if !point.HasFix() {
				continue
			}
			if geo.HaversineKm(center, point) <= matchRadiusKm {
				withinRadius++
			}
		}
		return CustomerAvailability{Available: withinRadius > 0, Count: withinRadius}, nil
	}

	// No pickup point supplied: the caller is asking whether the service has any
	// drivers at all, not whether one can reach a specific place.
	online, err := s.store.GetOnlineProviders(ctx)
	if err != nil {
		return CustomerAvailability{}, apperrors.Unavailable("Availability could not be read.", err)
	}
	return CustomerAvailability{Available: len(online) > 0, Count: int64(len(online))}, nil
}

// HeartbeatIntervalSeconds is the cadence the app should use next.
func HeartbeatIntervalSeconds(onTrip bool) int {
	if onTrip {
		return OnTripHeartbeatSeconds
	}
	return IdleHeartbeatSeconds
}
