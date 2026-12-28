package config

import (
	"cosmicforge/logistics/shared/go/redisx"
	"fmt"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	// CommunicationURL and CommunicationSecret reach communication-service
	// for rider chat and calls; both empty turns chat off.
	CommunicationURL    string
	CommunicationSecret []byte

	// TaxiURL reaches taxi-service for car prices on Send parcel; empty
	// shows the bike only.
	TaxiURL string

	AppEnv                     string
	ServiceName                string
	HTTPAddr                   string
	DatabaseURL                string
	Redis                      redisx.Config
	InternalServiceKey         string
	AvailabilityServiceURL     string
	BroadcastInitialRadiusKM   float64
	BroadcastRadiusIncrementKM float64
	BroadcastMaxAttempts       int
	BroadcastWindow            time.Duration
	// How long a commerce mission may search for its first rider, and for a
	// replacement after losing one, before it is given up.
	CommerceFirstSearchWindow       time.Duration
	CommerceReplacementSearchWindow time.Duration
	// How wide a replacement search starts after a rider drops an order.
	CommercePriorityRadiusKM float64
	// Riders with this many cancellations within the window lose first-round
	// offers.
	RiderCancelPenaltyThreshold int
	RiderCancelPenaltyWindow    time.Duration
	WalletServiceURL            string
	WalletServiceSecret         []byte
	WalletServiceSource         string
	CustomerTokenSecret         []byte

	// Customer movement events. Disabled by default; enabling it requires the
	// customer-service origin and the shared HMAC secret.
	CustomerMovementEventsEnabled bool
	CustomerServiceURL            string
	CustomerServiceSecret         []byte
	// CustomerStandingEnforced refuses NEW customer bookings while
	// customer-service reports an administrative hold, and fails closed when
	// the standing cannot be confirmed. Off by default; requires
	// CustomerServiceURL (bare origin) and CustomerServiceSecret.
	CustomerStandingEnforced bool
	// HandoverSecret signs/verifies pickup & delivery handover codes (QR/OTP).
	// Service-local — no other service needs to match this value.
	HandoverSecret []byte
	// TrackTokenSecret signs short-lived customer live-track websocket tickets.
	TrackTokenSecret     []byte
	AvailabilityRadiusKM float64

	// RoutesAPIKey enables road-route lookups for the live delivery map and
	// the progress bar. A Google Cloud key with the Routes API enabled,
	// separate from the app-side Maps SDK key. Unset means routes are never
	// fetched and consumers fall back to straight-line geometry.
	RoutesAPIKey       string
	NotificationURL    string
	NotificationSecret []byte
	// Referral feed: announces new riders and completed onboarding to
	// referral-service. Off by default; when on, the URL (bare origin),
	// secret and pepper are all required. The pepper must be identical in
	// every service that feeds referral-service.
	ReferralFeedEnabled    bool
	ReferralServiceURL     string
	ReferralServiceSecret  []byte
	ReferralIdentityPepper []byte
	// Pricing shadow: also price every new booking with pricing-service, for
	// comparison only; it never changes a fare. URL is a bare origin.
	PricingShadowEnabled          bool
	PricingURL                    string
	PricingSecret                 string
	AnalyticsURL                  string
	AnalyticsSecret               []byte
	AnalyticsEventDeliveryEnabled bool
	ServiceSecrets                string
	// media-file-service integration, used by *_STORAGE_MODE=media (trip
	// proof, verification documents, vehicle documents, avatars) instead of
	// the local_private mode that only works on a single host. Bare origin —
	// mediaclient appends the full API path itself.
	MediaFileBaseURL      string
	MediaFileServiceToken string

	// Fleet internal API. Used by the marketplace relay to deliver provider
	// decisions and to verify provider acceptance. When the secret is empty
	// the marketplace clients fall back to their fail-closed variants rather
	// than half-working: an unconfigured deployment must refuse, not guess.
	FleetServiceURL    string
	FleetServiceSecret []byte
	// FleetEventsConsumerEnabled mounts POST /internal/fleet-events/v1/events
	// (W8, Section 61): Fleet organization, membership and asset eligibility
	// events become authority restrictions. Fleet is authenticated with
	// FLEET_PARTNER_SERVICE_SECRET. Default false.
	FleetEventsConsumerEnabled bool

	// VendorServiceSecret is the shared HMAC secret Vendor Service signs its
	// commerce quote requests with. Empty means this deployment does not serve
	// commerce quotes at all, and the route is not registered.
	VendorServiceSecret []byte

	// VerificationServiceSecret is the shared HMAC secret
	// verification-compliance-service signs its certification callbacks with.
	//
	// It is separate from VendorServiceSecret because certification and commerce
	// are different integrations with different callers. Sharing one secret
	// would mean any service able to quote a delivery could also certify a bike
	// for a product it has no authority over.
	VerificationServiceSecret    []byte
	VendorServiceURL             string
	RouteProvider                string
	RouteServiceURL              string
	RouteServiceTimeout          time.Duration
	CommerceEventDeliveryEnabled bool
	CommerceEventDeliveryPath    string

	// CommerceQuoteTTL is how long an issued commerce delivery quote stands.
	CommerceQuoteTTL    time.Duration
	FleetServiceCaller  string
	FleetServiceTimeout time.Duration

	// Customer serviceability/package-admission is additive and disabled by
	// default. It never changes the legacy booking route unless both controls
	// are explicitly enabled by deployment configuration.
	RouteServiceabilityEnabled bool
	PackagePolicyEnabled       bool

	// ── Section 8 capability matching ─────────────────────────────────────
	//
	// The pair is a two-stage rollout, not two independent switches:
	//
	//	MATCHING=false                    legacy bike_type matching only
	//	MATCHING=true, ENFORCE=false      SHADOW: decide and record, do not enforce
	//	MATCHING=true, ENFORCE=true       ENFORCED: hard parcel fit selects
	//
	// Shadow exists because enabling hard fit on an unsurveyed fleet would
	// refuse nearly every candidate as CAPABILITY_UNKNOWN and be
	// indistinguishable from a total outage. Run shadow, watch
	// dispatch_fleet_capability_completeness_percent, then enforce.
	CapabilityMatchingEnabled bool
	// CapabilityMatchingEnforce turns a measured decision into a selecting
	// one. It has no effect unless CapabilityMatchingEnabled is also true.
	CapabilityMatchingEnforce bool
	// SupplyPreviewEnabled mounts the read-only planning surface Vendor's
	// just-in-time orchestration reads before it commits.
	SupplyPreviewEnabled bool
	// CertificationRequiredProducts lists products that may only be served by
	// a formally certified bike, comma-separated. A legacy bike_type never
	// substitutes for a certificate for a product named here.
	CertificationRequiredProducts string
	// CapabilityMaintenanceInterval and MatchDecisionRetention drive the
	// eligibility-expiry and evidence-retention sweeper.
	CapabilityMaintenanceInterval time.Duration
	MatchDecisionRetention        time.Duration

	// ── Policy publication ingestion ──────────────────────────────────────
	//
	// PolicyIngestEnabled mounts the sink that turns a published network
	// catalogue into an immutable local snapshot. Matching always reads the
	// LOCAL snapshot, so this only changes where that snapshot comes from --
	// the control plane never becomes a synchronous dependency of assignment.
	PolicyIngestEnabled bool
	// AdminServiceCaller / AdminServiceSecret / AdminAllowedHosts configure
	// the authenticated read-back used when a catalogue travels as a
	// reference. An empty host allowlist disables read-back, which parks
	// referenced publications rather than rejecting them.
	AdminServiceCaller string
	AdminServiceSecret []byte
	AdminAllowedHosts  string
	// PolicyReconcileInterval is how often parked publications are retried.
	PolicyReconcileInterval    time.Duration
	ServiceabilityDegradedMode bool
	ServiceabilityTTL          time.Duration
	ServiceabilityMaxRouteKM   float64
	ServiceZoneCenterLat       float64
	ServiceZoneCenterLng       float64
	ServiceZoneRadiusKM        float64
	ServiceRestrictedZones     string

	// Additive Sections 7-8 capabilities. Every switch defaults false so the
	// established broadcast Request -> Trip flow remains the rollout default.
	SequentialAssignmentEnabled    bool
	DispatchQueueEnabled           bool
	OrganizationAssignmentEnabled  bool
	AdminAssistedAssignmentEnabled bool
	MultiVendorPlanningEnabled     bool
	AssignmentKillSwitch           bool
	AssignmentOfferWindow          time.Duration
	AssignmentWorkerInterval       time.Duration
	MetricsInterval                time.Duration
	AssignmentQueueRetryInterval   time.Duration
	PlanningMaxWeightGrams         int64
	PlanningMaxVolumeML            int64
	PlanningCapacityPolicyVersion  string
	AssignmentRolloutServiceTiers  string

	// Additive secure handover/evidence controls. Safe defaults preserve the
	// legacy Trip OTP/proof workflow until an environment opts in.
	HandoverChallengeEnabled    bool
	PickupEvidenceGateEnabled   bool
	DeliveryEvidenceGateEnabled bool
	HandoverQREnabled           bool
	// VendorOwnedHandoverEnabled exposes the separate VendorMission custody
	// authority. It is independent of marketplace Trip rollout and defaults off.
	VendorOwnedHandoverEnabled bool
	HandoverChallengeTTL       time.Duration
	// HandoverDeliveryTTL is how long the receiver's delivery code stays
	// valid: the whole delivery, not a few minutes.
	HandoverDeliveryTTL         time.Duration
	HandoverWorkerInterval      time.Duration
	HandoverCaptureSessionTTL   time.Duration
	HandoverResendCooldown      time.Duration
	HandoverMaxAttempts         int
	HandoverMaxResends          int
	HandoverPolicyVersion       string
	HandoverEmailAllowed        bool
	HandoverInAppAllowed        bool
	HandoverPushAllowed         bool
	HandoverSMSAllowed          bool
	RolloutPolicyVersion        string
	HandoverRolloutCustomerIDs  string
	HandoverRolloutSourceTypes  string
	HandoverRolloutSourceRefs   string
	HandoverRolloutServiceTiers string

	// Additive delivery-recovery and route-integrity controls. All default off
	// so existing Trip/failure/location behavior remains the rollout baseline.
	DeliveryRecoveryEnabled       bool
	ReturnWorkflowEnabled         bool
	HubHoldEnabled                bool
	ReplacementHandoverEnabled    bool
	RouteAlertsEnabled            bool
	OfflineReplayEnabled          bool
	ReceiverGracePeriod           time.Duration
	RecoverySameDayWindow         time.Duration
	RecoveryWorkerInterval        time.Duration
	ExternalOperationRetryLimit   int
	ExternalOperationBackoffBase  time.Duration
	ExternalOperationBackoffMax   time.Duration
	ExternalOperationLease        time.Duration
	ExternalServiceTimeout        time.Duration
	ApprovedHoldHubs              string
	RouteDeviationMeters          int
	RouteWrongWayToleranceDegrees int
	RouteStationaryThreshold      time.Duration
	RouteStaleThreshold           time.Duration
	RouteHighRiskDeviationMeters  int
	RouteHighRiskStaleThreshold   time.Duration
	RouteMaximumAccuracyMeters    float64
	OfflineMaximumClientClockSkew time.Duration

	// Organization marketplace feature flags. All default false: a write path
	// that is not explicitly enabled must not run.
	MarketplaceInternalAPIEnabled bool
	MarketplaceReservationEnabled bool
	MarketplaceExecutionEnabled   bool
	MarketplaceOutboxEnabled      bool
	// DispatchFleetCompletedWorkEnabled turns on canonical Fleet
	// completed-work delivery for organization-managed missions (Section 9
	// DSP-008). Default false: it is enabled only once Fleet's ingestion has
	// been certified against both Dispatch and Taxi.
	DispatchFleetCompletedWorkEnabled bool
	// DispatchManagedSettlementEnabled isolates corporate settlement from the
	// legacy direct-to-rider wallet path (Section 9 DSP-014). Default false
	// until Section 12 exists; turning it on stops corporate missions being
	// paid directly to the rider.
	DispatchManagedSettlementEnabled      bool
	MarketplaceProviderEligibilityEnabled bool
	MarketplaceVehicleEligibilityEnabled  bool
	PrivateExecutionEnabled               bool
	PrivateExecutionKillSwitch            bool
	// OrganizationProvidersEnabled lets fleet-partner-service create
	// organization-sponsored riders and request rider associations
	// (FLEET-10.2). Reads and the rider's own accept/decline stay mounted;
	// only Fleet's writes are gated. Default false.
	OrganizationProvidersEnabled      bool
	OrganizationProvidersKillSwitch   bool
	ProviderOrganizationOffersEnabled bool
	ProviderCompanyAssignmentsEnabled bool
	ProviderOrganizationModeEnabled   bool

	// Dispatch-to-fleet provider decision relay.
	FleetRelayEnabled       bool
	FleetRelayBatchSize     int
	FleetRelayLeaseDuration time.Duration
	FleetRelayRetryLimit    int
	FleetRelayBackoffBase   time.Duration
	FleetRelayInterval      time.Duration

	// Dispatch-to-fleet canonical event delivery. Separate from the relay
	// above: the relay carries provider decisions to fleet, this drains the
	// marketplace outbox of request, trip and proof events. They are gated
	// independently so event delivery can be enabled without also enabling
	// the decision relay, or held back while the relay runs.
	EventDeliveryEnabled     bool
	EventDeliveryPath        string
	EventDeliveryBatchSize   int
	EventDeliveryLease       time.Duration
	EventDeliveryRetryLimit  int
	EventDeliveryBackoffBase time.Duration
	EventDeliveryBackoffMax  time.Duration
	EventDeliveryInterval    time.Duration

	AccessTokenSecret  []byte
	RefreshTokenSecret []byte
	OTPSecret          []byte
	AccessTokenTTL     time.Duration
	RefreshTokenTTL    time.Duration
	OTPTTL             time.Duration
	OTPRateWindow      time.Duration
	OTPMaxRequests     int
	OTPMaxAttempts     int
	OTPLockoutTTL      time.Duration
	OTPDebug           bool

	// X4 (Fleet gap 60-2): FleetPlatformEventsEnabled records
	// provider.availability.changed / provider.verification.changed /
	// vehicle.verification.changed for riders linked to a Fleet organization
	// and relays them to Fleet's platform-events ingest over
	// FLEET_PARTNER_SERVICE_URL, signed as FLEET_PARTNER_SERVICE_CALLER with
	// FLEET_PARTNER_SERVICE_SECRET. Default false.
	FleetPlatformEventsEnabled bool

	// C6: HQ verification. VerificationIntakeEnabled
	// (DISPATCH_VERIFICATION_INTAKE_ENABLED) sends completed rider submissions
	// and new bikes to verification-compliance-service at
	// VerificationIntakeURL (DISPATCH_VERIFICATION_INTAKE_URL, bare origin),
	// signed with VerificationIntakeSecret (DISPATCH_VERIFICATION_INTAKE_SECRET),
	// and accepts its signed decisions (verified with DISPATCH_SERVICE_SECRETS,
	// which must name verification-compliance-service). While it is on, HQ is
	// the decider: the local admin review route is off unless
	// DISPATCH_VERIFICATION_LOCAL_REVIEW_ENABLED is set true.
	VerificationIntakeEnabled      bool
	VerificationIntakeURL          string
	VerificationIntakeSecret       string
	VerificationLocalReviewEnabled bool
}

// HQVerificationActive reports whether riders are verified by HQ.
func (c Config) HQVerificationActive() bool {
	return c.VerificationIntakeEnabled && strings.TrimSpace(c.VerificationIntakeURL) != "" && c.VerificationIntakeSecret != ""
}

func Load() (Config, error) {
	accessTokenSecret, err := requiredEnv("DISPATCH_RIDER_ACCESS_TOKEN_SECRET")
	if err != nil {
		return Config{}, err
	}
	refreshTokenSecret, err := requiredEnv("DISPATCH_RIDER_REFRESH_TOKEN_SECRET")
	if err != nil {
		return Config{}, err
	}
	otpSecret, err := requiredEnv("DISPATCH_RIDER_OTP_SECRET")
	if err != nil {
		return Config{}, err
	}
	walletServiceSecret, err := requiredEnv("WALLET_SERVICE_SECRET")
	if err != nil {
		return Config{}, err
	}

	cfg := Config{
		AppEnv:              getEnv("APP_ENV", "development"),
		CommunicationURL:    getEnv("DISPATCH_COMMUNICATION_URL", ""),
		TaxiURL:             getEnv("DISPATCH_TAXI_URL", ""),
		CommunicationSecret: []byte(getEnv("DISPATCH_COMMUNICATION_SECRET", "")),
		ServiceName:         getEnv("SERVICE_NAME", "driver-dispatch-delivery-service"),
		HTTPAddr:            getEnv("HTTP_ADDR", ":8103"),
		DatabaseURL:         getEnv("DISPATCH_DELIVERY_DATABASE_URL", "postgres://cosmicforge_logistics:cosmicforge_logistics@localhost:5435/dispatch_delivery_service?sslmode=disable"),
		Redis: redisx.Config{
			Addr:     getEnv("DISPATCH_DELIVERY_REDIS_ADDR", "localhost:6382"),
			Password: os.Getenv("DISPATCH_DELIVERY_REDIS_PASSWORD"),
			DB:       getEnvInt("DISPATCH_DELIVERY_REDIS_DB", 0),
		},
		InternalServiceKey:              getEnv("DISPATCH_DELIVERY_INTERNAL_SERVICE_KEY", "development-internal-service-key"),
		AvailabilityServiceURL:          getEnv("AVAILABILITY_SERVICE_URL", "http://localhost:8103"),
		BroadcastInitialRadiusKM:        getEnvFloat("BROADCAST_INITIAL_RADIUS_KM", 5),
		BroadcastRadiusIncrementKM:      getEnvFloat("BROADCAST_RADIUS_INCREMENT_KM", 3),
		BroadcastMaxAttempts:            getEnvInt("BROADCAST_MAX_ATTEMPTS", 3),
		BroadcastWindow:                 time.Duration(getEnvInt("BROADCAST_WINDOW_SECONDS", 30)) * time.Second,
		CommerceFirstSearchWindow:       time.Duration(getEnvInt("DISPATCH_COMMERCE_FIRST_SEARCH_SECONDS", 300)) * time.Second,
		CommerceReplacementSearchWindow: time.Duration(getEnvInt("DISPATCH_COMMERCE_REPLACEMENT_SEARCH_SECONDS", 600)) * time.Second,
		CommercePriorityRadiusKM:        getEnvFloat("DISPATCH_COMMERCE_PRIORITY_RADIUS_KM", 10),
		RiderCancelPenaltyThreshold:     getEnvInt("DISPATCH_RIDER_CANCEL_PENALTY_THRESHOLD", 3),
		RiderCancelPenaltyWindow:        time.Duration(getEnvInt("DISPATCH_RIDER_CANCEL_PENALTY_DAYS", 7)) * 24 * time.Hour,
		WalletServiceURL:                getEnv("WALLET_SERVICE_URL", "http://localhost:8105/api/v1/payment-wallet"),
		WalletServiceSecret:             []byte(walletServiceSecret),
		WalletServiceSource:             getEnv("WALLET_SERVICE_SOURCE", "dispatch-delivery-service"),
		CustomerTokenSecret:             []byte(getEnv("DISPATCH_CUSTOMER_TOKEN_SECRET", "development-customer-access-token-secret")),
		CustomerMovementEventsEnabled:   getEnvBool("DISPATCH_CUSTOMER_MOVEMENT_EVENTS_ENABLED", false),
		CustomerServiceURL:              os.Getenv("DISPATCH_CUSTOMER_SERVICE_URL"),
		CustomerServiceSecret:           []byte(os.Getenv("DISPATCH_CUSTOMER_SERVICE_SECRET")),
		CustomerStandingEnforced:        getEnvBool("DISPATCH_CUSTOMER_STANDING_ENFORCED", false),
		HandoverSecret:                  []byte(getEnv(sharedKey("HANDOVER_CODE_SECRET"), "development-handover-code-secret")),
		TrackTokenSecret:                []byte(getEnv("DISPATCH_TRACK_TOKEN_SECRET", "development-dispatch-track-token-secret")),
		AvailabilityRadiusKM:            getEnvFloat("DISPATCH_AVAILABILITY_RADIUS_KM", 10),
		RoutesAPIKey:                    os.Getenv("DISPATCH_ROUTES_API_KEY"),
		FleetServiceURL:                 getEnv(sharedKey("FLEET_PARTNER_SERVICE_URL"), ""),
		FleetServiceSecret:              []byte(getEnv(sharedKey("FLEET_PARTNER_SERVICE_SECRET"), "")),
		FleetEventsConsumerEnabled:      getEnvBool("DISPATCH_FLEET_EVENTS_CONSUMER_ENABLED", false),
		VendorServiceSecret:             []byte(getEnv("VENDOR_SERVICE_SECRET", "")),
		VerificationServiceSecret:       []byte(getEnv("VERIFICATION_SERVICE_SECRET", "")),
		VendorServiceURL:                getEnv("VENDOR_SERVICE_URL", ""),
		RouteProvider:                   getEnv("DISPATCH_ROUTE_PROVIDER", "platform"),
		RouteServiceURL:                 getEnv("DISPATCH_ROUTE_SERVICE_URL", ""),
		RouteServiceTimeout:             time.Duration(getEnvInt("DISPATCH_ROUTE_SERVICE_TIMEOUT_SECONDS", 5)) * time.Second,
		CommerceEventDeliveryEnabled:    getEnvBool("DISPATCH_COMMERCE_EVENT_DELIVERY_ENABLED", false),
		CommerceEventDeliveryPath:       getEnv("DISPATCH_COMMERCE_EVENT_DELIVERY_PATH", "/api/v1/internal/dispatch/v1/commerce/events"),
		CommerceQuoteTTL:                time.Duration(getEnvInt("COMMERCE_QUOTE_TTL_SECONDS", 900)) * time.Second,
		FleetServiceCaller:              getEnv(sharedKey("FLEET_PARTNER_SERVICE_CALLER"), "driver-dispatch-delivery-service"),
		FleetServiceTimeout:             time.Duration(getEnvInt(sharedKey("FLEET_PARTNER_SERVICE_TIMEOUT_SECONDS"), 5)) * time.Second,
		RouteServiceabilityEnabled:      getEnvBool("DISPATCH_ROUTE_SERVICEABILITY_ENABLED", false),
		PackagePolicyEnabled:            getEnvBool("DISPATCH_PACKAGE_POLICY_ENABLED", false),

		CapabilityMatchingEnabled:      getEnvBool("DISPATCH_CAPABILITY_MATCHING_ENABLED", false),
		CapabilityMatchingEnforce:      getEnvBool("DISPATCH_CAPABILITY_MATCHING_ENFORCE", false),
		SupplyPreviewEnabled:           getEnvBool("DISPATCH_SUPPLY_PREVIEW_ENABLED", false),
		CertificationRequiredProducts:  os.Getenv("DISPATCH_CERTIFICATION_REQUIRED_PRODUCTS"),
		PolicyIngestEnabled:            getEnvBool("DISPATCH_POLICY_INGEST_ENABLED", false),
		AdminServiceCaller:             getEnv("DISPATCH_ADMIN_SERVICE_CALLER", "dispatch-delivery-service"),
		AdminServiceSecret:             []byte(os.Getenv("DISPATCH_ADMIN_SERVICE_SECRET")),
		AdminAllowedHosts:              os.Getenv("DISPATCH_ADMIN_ALLOWED_HOSTS"),
		PolicyReconcileInterval:        time.Duration(getEnvInt("DISPATCH_POLICY_RECONCILE_INTERVAL_SECONDS", 120)) * time.Second,
		CapabilityMaintenanceInterval:  time.Duration(getEnvInt("DISPATCH_CAPABILITY_MAINTENANCE_INTERVAL_SECONDS", 900)) * time.Second,
		MatchDecisionRetention:         time.Duration(getEnvInt("DISPATCH_MATCH_DECISION_RETENTION_DAYS", 30)) * 24 * time.Hour,
		ServiceabilityDegradedMode:     getEnvBool("DISPATCH_SERVICEABILITY_DEGRADED_MODE_ENABLED", false),
		ServiceabilityTTL:              time.Duration(getEnvInt("DISPATCH_SERVICEABILITY_TTL_SECONDS", 900)) * time.Second,
		ServiceabilityMaxRouteKM:       getEnvFloat("DISPATCH_SERVICEABILITY_MAX_ROUTE_KM", 60),
		ServiceZoneCenterLat:           getEnvFloat("DISPATCH_SERVICE_ZONE_CENTER_LAT", 0),
		ServiceZoneCenterLng:           getEnvFloat("DISPATCH_SERVICE_ZONE_CENTER_LNG", 0),
		ServiceZoneRadiusKM:            getEnvFloat("DISPATCH_SERVICE_ZONE_RADIUS_KM", 0),
		ServiceRestrictedZones:         getEnv("DISPATCH_SERVICE_RESTRICTED_ZONES", ""),
		SequentialAssignmentEnabled:    getEnvBool("DISPATCH_SEQUENTIAL_MATCHING_ENABLED", getEnvBool("DISPATCH_SEQUENTIAL_ASSIGNMENT_ENABLED", false)),
		DispatchQueueEnabled:           getEnvBool("DISPATCH_QUEUE_ENABLED", false),
		OrganizationAssignmentEnabled:  getEnvBool("DISPATCH_ORGANIZATION_ASSIGNMENT_ENABLED", false),
		AdminAssistedAssignmentEnabled: getEnvBool("DISPATCH_ADMIN_ASSISTED_ASSIGNMENT_ENABLED", false),
		MultiVendorPlanningEnabled:     getEnvBool("DISPATCH_MULTI_STOP_MISSIONS_ENABLED", getEnvBool("DISPATCH_MULTI_VENDOR_PLANNING_ENABLED", false)),
		AssignmentKillSwitch:           getEnvBool("DISPATCH_ASSIGNMENT_KILL_SWITCH", false),
		AssignmentOfferWindow:          time.Duration(getEnvInt("DISPATCH_ASSIGNMENT_OFFER_WINDOW_SECONDS", 75)) * time.Second,
		AssignmentWorkerInterval:       time.Duration(getEnvInt("DISPATCH_ASSIGNMENT_WORKER_INTERVAL_SECONDS", 5)) * time.Second,
		MetricsInterval:                time.Duration(getEnvInt("DISPATCH_METRICS_INTERVAL_SECONDS", 30)) * time.Second,
		AssignmentQueueRetryInterval:   time.Duration(getEnvInt("DISPATCH_QUEUE_RETRY_INTERVAL_SECONDS", 90)) * time.Second,
		PlanningMaxWeightGrams:         int64(getEnvInt("DISPATCH_MOTORCYCLE_MAX_WEIGHT_GRAMS", 25000)),
		PlanningMaxVolumeML:            int64(getEnvInt("DISPATCH_MOTORCYCLE_MAX_VOLUME_ML", 120000)),
		PlanningCapacityPolicyVersion:  getEnv("DISPATCH_CAPACITY_POLICY_VERSION", "dispatch_motorcycle_capacity_v1"),
		AssignmentRolloutServiceTiers:  getEnv("DISPATCH_ASSIGNMENT_ROLLOUT_SERVICE_TIERS", ""),
		HandoverChallengeEnabled:       getEnvBool("DISPATCH_HANDOVER_CHALLENGE_ENABLED", false),
		PickupEvidenceGateEnabled:      getEnvBool("DISPATCH_PICKUP_EVIDENCE_GATE_ENABLED", false),
		DeliveryEvidenceGateEnabled:    getEnvBool("DISPATCH_DELIVERY_EVIDENCE_GATE_ENABLED", false),
		HandoverQREnabled:              getEnvBool("DISPATCH_HANDOVER_QR_ENABLED", false),
		VendorOwnedHandoverEnabled:     getEnvBool("DISPATCH_VENDOR_OWNED_HANDOVER_ENABLED", false),
		HandoverChallengeTTL:           time.Duration(getEnvInt("DISPATCH_HANDOVER_CHALLENGE_TTL_SECONDS", 900)) * time.Second,
		HandoverDeliveryTTL:            time.Duration(getEnvInt("DISPATCH_HANDOVER_DELIVERY_TTL_SECONDS", 6*60*60)) * time.Second,
		HandoverWorkerInterval:         time.Duration(getEnvInt("DISPATCH_HANDOVER_WORKER_INTERVAL_SECONDS", 30)) * time.Second,
		HandoverCaptureSessionTTL:      time.Duration(getEnvInt("DISPATCH_EVIDENCE_CAPTURE_SESSION_TTL_SECONDS", 600)) * time.Second,
		HandoverResendCooldown:         time.Duration(getEnvInt("DISPATCH_HANDOVER_RESEND_COOLDOWN_SECONDS", 45)) * time.Second,
		HandoverMaxAttempts:            getEnvInt("DISPATCH_HANDOVER_MAX_ATTEMPTS", 5),
		HandoverMaxResends:             getEnvInt("DISPATCH_HANDOVER_MAX_RESENDS", 5),
		HandoverPolicyVersion:          getEnv("DISPATCH_HANDOVER_POLICY_VERSION", "dispatch_secure_handover_v1"),
		HandoverEmailAllowed:           getEnvBool("DELIVERY_HANDOVER_EMAIL_ALLOWED", true),
		HandoverInAppAllowed:           getEnvBool("DELIVERY_HANDOVER_IN_APP_ALLOWED", true),
		HandoverPushAllowed:            getEnvBool("DELIVERY_HANDOVER_PUSH_ALLOWED", true),
		HandoverSMSAllowed:             getEnvBool("DELIVERY_HANDOVER_SMS_ALLOWED", false),
		RolloutPolicyVersion:           getEnv("DISPATCH_ROLLOUT_POLICY_VERSION", "dispatch_rollout_v1"),
		HandoverRolloutCustomerIDs:     getEnv("DISPATCH_HANDOVER_ROLLOUT_CUSTOMER_IDS", ""),
		HandoverRolloutSourceTypes:     getEnv("DISPATCH_HANDOVER_ROLLOUT_SOURCE_TYPES", ""),
		HandoverRolloutSourceRefs:      getEnv("DISPATCH_HANDOVER_ROLLOUT_SOURCE_REFS", ""),
		HandoverRolloutServiceTiers:    getEnv("DISPATCH_HANDOVER_ROLLOUT_SERVICE_TIERS", ""),
		DeliveryRecoveryEnabled:        getEnvBool("DISPATCH_DELIVERY_RECOVERY_ENABLED", false),
		ReturnWorkflowEnabled:          getEnvBool("DISPATCH_RETURN_WORKFLOW_ENABLED", false),
		HubHoldEnabled:                 getEnvBool("DISPATCH_HUB_HOLD_ENABLED", false),
		ReplacementHandoverEnabled:     getEnvBool("DISPATCH_REPLACEMENT_HANDOVER_ENABLED", false),
		RouteAlertsEnabled:             getEnvBool("DISPATCH_ROUTE_ALERTS_ENABLED", false),
		OfflineReplayEnabled:           getEnvBool("DISPATCH_OFFLINE_REPLAY_ENABLED", false),
		ReceiverGracePeriod:            time.Duration(getEnvInt("DISPATCH_RECEIVER_GRACE_PERIOD_SECONDS", 600)) * time.Second,
		RecoverySameDayWindow:          time.Duration(getEnvInt("DISPATCH_RECOVERY_SAME_DAY_WINDOW_SECONDS", 28800)) * time.Second,
		RecoveryWorkerInterval:         time.Duration(getEnvInt("DISPATCH_RECOVERY_WORKER_INTERVAL_SECONDS", 10)) * time.Second,
		ExternalOperationRetryLimit:    getEnvInt("DISPATCH_EXTERNAL_OPERATION_RETRY_LIMIT", 10),
		ExternalOperationBackoffBase:   time.Duration(getEnvInt("DISPATCH_EXTERNAL_OPERATION_BACKOFF_BASE_SECONDS", 5)) * time.Second,
		ExternalOperationBackoffMax:    time.Duration(getEnvInt("DISPATCH_EXTERNAL_OPERATION_BACKOFF_MAX_SECONDS", 900)) * time.Second,
		ExternalOperationLease:         time.Duration(getEnvInt("DISPATCH_EXTERNAL_OPERATION_LEASE_SECONDS", 60)) * time.Second,
		ExternalServiceTimeout:         time.Duration(getEnvInt("DISPATCH_EXTERNAL_SERVICE_TIMEOUT_SECONDS", 10)) * time.Second,
		ApprovedHoldHubs:               getEnv("DISPATCH_APPROVED_HOLD_HUBS", ""),
		RouteDeviationMeters:           getEnvInt("DISPATCH_ROUTE_DEVIATION_METERS", 250),
		RouteWrongWayToleranceDegrees:  getEnvInt("DISPATCH_ROUTE_WRONG_WAY_TOLERANCE_DEGREES", 110),
		RouteStationaryThreshold:       time.Duration(getEnvInt("DISPATCH_ROUTE_STATIONARY_SECONDS", 600)) * time.Second,
		RouteStaleThreshold:            time.Duration(getEnvInt("DISPATCH_ROUTE_STALE_SECONDS", 120)) * time.Second,
		RouteHighRiskDeviationMeters:   getEnvInt("DISPATCH_ROUTE_HIGH_RISK_DEVIATION_METERS", 120),
		RouteHighRiskStaleThreshold:    time.Duration(getEnvInt("DISPATCH_ROUTE_HIGH_RISK_STALE_SECONDS", 60)) * time.Second,
		RouteMaximumAccuracyMeters:     getEnvFloat("DISPATCH_ROUTE_MAX_ACCURACY_METERS", 150),
		OfflineMaximumClientClockSkew:  time.Duration(getEnvInt("DISPATCH_OFFLINE_MAX_CLOCK_SKEW_SECONDS", 600)) * time.Second,

		MarketplaceInternalAPIEnabled:         getEnvBool("DISPATCH_MARKETPLACE_INTERNAL_API_ENABLED", false),
		MarketplaceReservationEnabled:         getEnvBool("DISPATCH_ORGANIZATION_RESERVATION_ENABLED", false),
		MarketplaceExecutionEnabled:           getEnvBool("DISPATCH_ORGANIZATION_EXECUTION_ENABLED", false),
		MarketplaceOutboxEnabled:              getEnvBool("DISPATCH_MARKETPLACE_OUTBOX_ENABLED", false),
		DispatchFleetCompletedWorkEnabled:     getEnvBool("DISPATCH_FLEET_COMPLETED_WORK_ENABLED", false),
		DispatchManagedSettlementEnabled:      getEnvBool("DISPATCH_MANAGED_SETTLEMENT_ENABLED", false),
		MarketplaceProviderEligibilityEnabled: getEnvBool("DISPATCH_PROVIDER_ELIGIBILITY_ENABLED", false),
		MarketplaceVehicleEligibilityEnabled:  getEnvBool("DISPATCH_VEHICLE_ELIGIBILITY_ENABLED", false),
		PrivateExecutionEnabled:               getEnvBool("DISPATCH_PRIVATE_EXECUTION_ENABLED", false),
		PrivateExecutionKillSwitch:            getEnvBool("DISPATCH_PRIVATE_EXECUTION_KILL_SWITCH", false),
		OrganizationProvidersEnabled:          getEnvBool("DISPATCH_ORGANIZATION_PROVIDERS_ENABLED", false),
		OrganizationProvidersKillSwitch:       getEnvBool("DISPATCH_ORGANIZATION_PROVIDERS_KILL_SWITCH", false),
		ProviderOrganizationOffersEnabled:     getEnvBool("DISPATCH_PROVIDER_ORGANIZATION_OFFERS_ENABLED", false),
		ProviderCompanyAssignmentsEnabled:     getEnvBool("DISPATCH_PROVIDER_COMPANY_ASSIGNMENTS_ENABLED", false),
		ProviderOrganizationModeEnabled:       getEnvBool(sharedKey("PROVIDER_ORGANIZATION_MODE_ENABLED"), false),

		FleetRelayEnabled:       getEnvBool("DISPATCH_FLEET_RELAY_ENABLED", false),
		FleetRelayBatchSize:     getEnvInt("DISPATCH_FLEET_RELAY_BATCH_SIZE", 20),
		FleetRelayLeaseDuration: time.Duration(getEnvInt("DISPATCH_FLEET_RELAY_LEASE_DURATION", 120)) * time.Second,
		FleetRelayRetryLimit:    getEnvInt("DISPATCH_FLEET_RELAY_RETRY_LIMIT", 10),
		FleetRelayBackoffBase:   time.Duration(getEnvInt("DISPATCH_FLEET_RELAY_BACKOFF_BASE", 5)) * time.Second,
		FleetRelayInterval:      time.Duration(getEnvInt("DISPATCH_FLEET_RELAY_INTERVAL_SECONDS", 5)) * time.Second,

		EventDeliveryEnabled:     getEnvBool("DISPATCH_EVENT_DELIVERY_ENABLED", false),
		EventDeliveryPath:        getEnv("DISPATCH_EVENT_DELIVERY_PATH", "/internal/fleet-partner/v1/events"),
		EventDeliveryBatchSize:   getEnvInt("DISPATCH_EVENT_DELIVERY_BATCH_SIZE", 25),
		EventDeliveryLease:       time.Duration(getEnvInt("DISPATCH_EVENT_DELIVERY_LEASE_SECONDS", 120)) * time.Second,
		EventDeliveryRetryLimit:  getEnvInt("DISPATCH_EVENT_DELIVERY_RETRY_LIMIT", 10),
		EventDeliveryBackoffBase: time.Duration(getEnvInt("DISPATCH_EVENT_DELIVERY_BACKOFF_BASE_SECONDS", 5)) * time.Second,
		EventDeliveryBackoffMax:  time.Duration(getEnvInt("DISPATCH_EVENT_DELIVERY_BACKOFF_MAX_SECONDS", 900)) * time.Second,
		EventDeliveryInterval:    time.Duration(getEnvInt("DISPATCH_EVENT_DELIVERY_INTERVAL_SECONDS", 5)) * time.Second,
		AccessTokenSecret:        []byte(accessTokenSecret),
		RefreshTokenSecret:       []byte(refreshTokenSecret),
		OTPSecret:                []byte(otpSecret),
		AccessTokenTTL:           time.Duration(getEnvInt("DISPATCH_RIDER_JWT_ACCESS_TTL_MINUTES", 15)) * time.Minute,
		RefreshTokenTTL:          time.Duration(getEnvInt("DISPATCH_RIDER_JWT_REFRESH_TTL_DAYS", 30)) * 24 * time.Hour,
		OTPTTL:                   time.Duration(getEnvInt("DISPATCH_RIDER_OTP_TTL_MINUTES", 10)) * time.Minute,
		OTPRateWindow:            time.Duration(getEnvInt("DISPATCH_RIDER_OTP_RATE_LIMIT_WINDOW_MINUTES", 10)) * time.Minute,
		OTPMaxRequests:           getEnvInt("DISPATCH_RIDER_OTP_RATE_LIMIT_MAX", 3),
		OTPMaxAttempts:           getEnvInt("DISPATCH_RIDER_OTP_MAX_ATTEMPTS", 3),
		OTPLockoutTTL:            time.Duration(getEnvInt("DISPATCH_RIDER_OTP_LOCKOUT_MINUTES", 30)) * time.Minute,
		OTPDebug:                 getEnvBool("DISPATCH_RIDER_DEBUG_OTP", false),

		// Notification-service integration is optional: when unset, lifecycle
		// notifications no-op and the app notification proxy routes are skipped.
		NotificationURL:               getEnv("DISPATCH_NOTIFICATION_URL", ""),
		AnalyticsURL:                  getEnv("DISPATCH_ANALYTICS_URL", ""),
		AnalyticsSecret:               []byte(getEnv("DISPATCH_ANALYTICS_SECRET", "")),
		AnalyticsEventDeliveryEnabled: getEnvBool("DISPATCH_ANALYTICS_EVENT_DELIVERY_ENABLED", false),
		NotificationSecret:            []byte(getEnv("DISPATCH_NOTIFICATION_SECRET", "")),
		ReferralFeedEnabled:           getEnvBool("DISPATCH_REFERRAL_FEED_ENABLED", false),
		ReferralServiceURL:            getEnv("DISPATCH_REFERRAL_SERVICE_URL", ""),
		ReferralServiceSecret:         []byte(getEnv("DISPATCH_REFERRAL_SERVICE_SECRET", "")),
		ReferralIdentityPepper:        []byte(getEnv("DISPATCH_REFERRAL_IDENTITY_PEPPER", "")),
		PricingShadowEnabled:          getEnvBool("DISPATCH_PRICING_SHADOW_ENABLED", false),
		PricingURL:                    getEnv("DISPATCH_PRICING_URL", ""),
		PricingSecret:                 getEnv("DISPATCH_PRICING_SECRET", ""),
		// HMAC secrets trusted for internal service-to-service calls
		// (name=secret pairs). Used by the internal identity endpoint that
		// support-dispute-service calls to resolve rider identities.
		ServiceSecrets:        getEnv("DISPATCH_SERVICE_SECRETS", "support-dispute-service=development-support-dispute-service-secret"),
		MediaFileBaseURL:      getEnv("MEDIA_FILE_BASE_URL", "http://localhost:8109"),
		MediaFileServiceToken: getEnv("MEDIA_FILE_SERVICE_TOKEN", "development-media-token"),

		// X4 (Fleet gap 60-2).
		FleetPlatformEventsEnabled: getEnvBool("DISPATCH_FLEET_PLATFORM_EVENTS_ENABLED", false),

		VerificationIntakeEnabled: getEnvBool("DISPATCH_VERIFICATION_INTAKE_ENABLED", false),
		VerificationIntakeURL:     strings.TrimSpace(os.Getenv("DISPATCH_VERIFICATION_INTAKE_URL")),
		VerificationIntakeSecret:  strings.TrimSpace(os.Getenv("DISPATCH_VERIFICATION_INTAKE_SECRET")),
	}
	if cfg.FleetPlatformEventsEnabled && (strings.TrimSpace(cfg.FleetServiceURL) == "" || len(cfg.FleetServiceSecret) == 0) {
		return Config{}, fmt.Errorf("FLEET_PARTNER_SERVICE_URL and FLEET_PARTNER_SERVICE_SECRET are required when DISPATCH_FLEET_PLATFORM_EVENTS_ENABLED is true")
	}
	if cfg.FleetEventsConsumerEnabled && len(cfg.FleetServiceSecret) == 0 {
		return Config{}, fmt.Errorf("FLEET_PARTNER_SERVICE_SECRET is required when DISPATCH_FLEET_EVENTS_CONSUMER_ENABLED is true")
	}
	if cfg.ProviderOrganizationModeEnabled &&
		(strings.TrimSpace(cfg.FleetServiceURL) == "" || strings.TrimSpace(cfg.FleetServiceCaller) == "" || len(cfg.FleetServiceSecret) == 0) {
		return Config{}, fmt.Errorf("FLEET_PARTNER_SERVICE_URL, FLEET_PARTNER_SERVICE_CALLER and FLEET_PARTNER_SERVICE_SECRET are required when PROVIDER_ORGANIZATION_MODE_ENABLED is true")
	}
	if cfg.OTPDebug && cfg.AppEnv != "development" && cfg.AppEnv != "test" {
		return Config{}, fmt.Errorf("DISPATCH_RIDER_DEBUG_OTP is prohibited outside development/test")
	}
	if (cfg.CommunicationURL == "") != (len(cfg.CommunicationSecret) == 0) || (len(cfg.CommunicationSecret) > 0 && len(cfg.CommunicationSecret) < 32) {
		return Config{}, fmt.Errorf("DISPATCH_COMMUNICATION_URL and DISPATCH_COMMUNICATION_SECRET must be set together, with a secret of at least 32 bytes")
	}
	if len(cfg.HandoverSecret) < 16 {
		return Config{}, fmt.Errorf("HANDOVER_CODE_SECRET must contain at least 16 bytes")
	}
	if string(cfg.HandoverSecret) == string(cfg.OTPSecret) {
		return Config{}, fmt.Errorf("HANDOVER_CODE_SECRET must be separate from the authentication OTP key")
	}
	if cfg.AppEnv != "development" && cfg.AppEnv != "test" && strings.HasPrefix(string(cfg.HandoverSecret), "development-") {
		return Config{}, fmt.Errorf("a deployment handover key is required outside development")
	}
	if cfg.AppEnv != "development" && cfg.AppEnv != "test" && strings.HasPrefix(string(cfg.TrackTokenSecret), "development-") {
		return Config{}, fmt.Errorf("DISPATCH_TRACK_TOKEN_SECRET must be set outside development")
	}
	if (cfg.PickupEvidenceGateEnabled || cfg.DeliveryEvidenceGateEnabled || cfg.HandoverQREnabled) && !cfg.HandoverChallengeEnabled {
		return Config{}, fmt.Errorf("DISPATCH_HANDOVER_CHALLENGE_ENABLED is required for evidence gates and handover QR")
	}
	if cfg.HandoverChallengeEnabled && strings.TrimSpace(cfg.HandoverRolloutCustomerIDs) == "" &&
		strings.TrimSpace(cfg.HandoverRolloutSourceTypes) == "" && strings.TrimSpace(cfg.HandoverRolloutSourceRefs) == "" {
		return Config{}, fmt.Errorf("a server-owned handover rollout cohort is required when DISPATCH_HANDOVER_CHALLENGE_ENABLED is true")
	}
	if cfg.VendorOwnedHandoverEnabled && (len(cfg.VendorServiceSecret) == 0 || strings.TrimSpace(cfg.NotificationURL) == "" || len(cfg.NotificationSecret) == 0) {
		return Config{}, fmt.Errorf("VENDOR_SERVICE_SECRET, DISPATCH_NOTIFICATION_URL and DISPATCH_NOTIFICATION_SECRET are required when DISPATCH_VENDOR_OWNED_HANDOVER_ENABLED is true")
	}
	if cfg.MultiVendorPlanningEnabled && (!cfg.HandoverChallengeEnabled || !cfg.PickupEvidenceGateEnabled || !cfg.DeliveryEvidenceGateEnabled) {
		return Config{}, fmt.Errorf("protected handover plus pickup and delivery evidence are required when DISPATCH_MULTI_STOP_MISSIONS_ENABLED is true")
	}
	if cfg.MultiVendorPlanningEnabled && !csvContains(cfg.HandoverRolloutSourceTypes, "VENDOR_COMMERCE") {
		return Config{}, fmt.Errorf("VENDOR_COMMERCE must be selected by DISPATCH_HANDOVER_ROLLOUT_SOURCE_TYPES when multi-stop missions are enabled")
	}
	if cfg.SequentialAssignmentEnabled && strings.TrimSpace(cfg.AssignmentRolloutServiceTiers) == "" {
		return Config{}, fmt.Errorf("DISPATCH_ASSIGNMENT_ROLLOUT_SERVICE_TIERS is required when sequential matching is enabled")
	}
	if cfg.DispatchQueueEnabled && !cfg.SequentialAssignmentEnabled && !cfg.OrganizationAssignmentEnabled && !cfg.AdminAssistedAssignmentEnabled {
		return Config{}, fmt.Errorf("at least one assignment strategy is required when DISPATCH_QUEUE_ENABLED is true")
	}
	if (cfg.ReturnWorkflowEnabled || cfg.HubHoldEnabled || cfg.ReplacementHandoverEnabled) && !cfg.DeliveryRecoveryEnabled {
		return Config{}, fmt.Errorf("DISPATCH_DELIVERY_RECOVERY_ENABLED is required for return, hub-hold or replacement recovery")
	}
	if cfg.ReturnWorkflowEnabled && strings.TrimSpace(cfg.RouteServiceURL) == "" {
		return Config{}, fmt.Errorf("DISPATCH_ROUTE_SERVICE_URL is required when DISPATCH_RETURN_WORKFLOW_ENABLED is true")
	}
	if cfg.ReturnWorkflowEnabled && !cfg.SequentialAssignmentEnabled {
		return Config{}, fmt.Errorf("DISPATCH_SEQUENTIAL_MATCHING_ENABLED is required when DISPATCH_RETURN_WORKFLOW_ENABLED is true")
	}
	if cfg.HubHoldEnabled && strings.TrimSpace(cfg.ApprovedHoldHubs) == "" {
		return Config{}, fmt.Errorf("DISPATCH_APPROVED_HOLD_HUBS is required when DISPATCH_HUB_HOLD_ENABLED is true")
	}
	if cfg.ReplacementHandoverEnabled && !cfg.SequentialAssignmentEnabled {
		return Config{}, fmt.Errorf("DISPATCH_SEQUENTIAL_MATCHING_ENABLED is required when DISPATCH_REPLACEMENT_HANDOVER_ENABLED is true")
	}
	if cfg.ReplacementHandoverEnabled && !cfg.HandoverChallengeEnabled {
		return Config{}, fmt.Errorf("DISPATCH_HANDOVER_CHALLENGE_ENABLED is required when DISPATCH_REPLACEMENT_HANDOVER_ENABLED is true")
	}
	if cfg.OfflineReplayEnabled && !cfg.RouteAlertsEnabled {
		return Config{}, fmt.Errorf("DISPATCH_ROUTE_ALERTS_ENABLED is required when DISPATCH_OFFLINE_REPLAY_ENABLED is true")
	}
	if cfg.RouteAlertsEnabled && strings.TrimSpace(cfg.RouteServiceURL) == "" {
		return Config{}, fmt.Errorf("DISPATCH_ROUTE_SERVICE_URL is required when DISPATCH_ROUTE_ALERTS_ENABLED is true")
	}
	// The HQ path is the default once the intake is configured.
	cfg.VerificationLocalReviewEnabled = getEnvBool("DISPATCH_VERIFICATION_LOCAL_REVIEW_ENABLED", !cfg.HQVerificationActive())
	if cfg.CustomerStandingEnforced {
		if strings.TrimSpace(cfg.CustomerServiceURL) == "" || len(cfg.CustomerServiceSecret) == 0 {
			return Config{}, fmt.Errorf("DISPATCH_CUSTOMER_SERVICE_URL and DISPATCH_CUSTOMER_SERVICE_SECRET are required when DISPATCH_CUSTOMER_STANDING_ENFORCED is true")
		}
		if parsed, err := url.Parse(strings.TrimSpace(cfg.CustomerServiceURL)); err != nil || parsed.Scheme == "" || parsed.Host == "" || strings.Trim(parsed.Path, "/") != "" {
			return Config{}, fmt.Errorf("DISPATCH_CUSTOMER_SERVICE_URL must be a bare origin when DISPATCH_CUSTOMER_STANDING_ENFORCED is true")
		}
	}
	return cfg, nil
}

func csvContains(raw, expected string) bool {
	expected = strings.ToUpper(strings.TrimSpace(expected))
	for _, value := range strings.Split(raw, ",") {
		if strings.ToUpper(strings.TrimSpace(value)) == expected {
			return true
		}
	}
	return false
}

func getEnvFloat(key string, fallback float64) float64 {
	value := os.Getenv(key)
	if value == "" {
		return fallback
	}
	parsed, err := strconv.ParseFloat(value, 64)
	if err != nil {
		return fallback
	}
	return parsed
}

func getEnv(key string, fallback string) string {
	value := os.Getenv(key)
	if value == "" {
		return fallback
	}

	return value
}

func getEnvInt(key string, fallback int) int {
	value := os.Getenv(key)
	if value == "" {
		return fallback
	}

	parsed, err := strconv.Atoi(value)
	if err != nil {
		return fallback
	}

	return parsed
}

func getEnvBool(key string, fallback bool) bool {
	value := strings.TrimSpace(os.Getenv(key))
	if value == "" {
		return fallback
	}

	parsed, err := strconv.ParseBool(value)
	if err != nil {
		return fallback
	}

	return parsed
}

func requiredEnv(key string) (string, error) {
	value := strings.TrimSpace(os.Getenv(key))
	if value == "" {
		return "", fmt.Errorf("required environment variable %s is not set", key)
	}

	return value, nil
}

// sharedKey names a setting that every driver mode reads under the same
// name. When the modes run together in driver-service each one reads its own
// DISPATCH_-prefixed copy first, so they can hold different values (each mode
// signs to Fleet as itself, for example). Run on its own, the unprefixed name
// still works exactly as before.
func sharedKey(key string) string {
	if _, ok := os.LookupEnv("DISPATCH_" + key); ok {
		return "DISPATCH_" + key
	}
	return key
}
