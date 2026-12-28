package app

import (
	"context"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/admininterventions"
	taxiadminread "cosmicforge/logistics/services/driver-service/taxi/internal/features/adminread"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/adminresources"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/customertracking"
	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"cosmicforge/logistics/shared/go/adminpolicyenv"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/commcontract/driverchat"
	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/journeyshare"
	"encoding/base64"
	"errors"
	"github.com/jackc/pgx/v5/pgxpool"
	"log"

	"cosmicforge/logistics/shared/go/pricingclient"
	"cosmicforge/logistics/shared/go/pricingclient/fuelrelay"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"

	"cosmicforge/logistics/services/driver-service/taxi/internal/adminaudit"
	"cosmicforge/logistics/services/driver-service/taxi/internal/config"
	"cosmicforge/logistics/services/driver-service/taxi/internal/database"

	providerauthclients "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/clients"
	providerauthhttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/http"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/repositories"
	providerauthusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/usecases"

	"cosmicforge/logistics/services/driver-service/taxi/internal/features/hqverification"
	providerapprovalhttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_approval/http"
	providerapprovalrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_approval/repositories"
	providerapprovalusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_approval/usecases"
	providerprofilehttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_profile/http"
	providerprofilerepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_profile/repositories"
	providerprofileusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_profile/usecases"
	provideruploadshttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_uploads/http"
	provideruploadsusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_uploads/usecases"

	availabilityhttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/http"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/repositories"
	availabilityusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/usecases"

	marketrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/markets/repositories"

	bookingclients "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/clients"
	bookinghttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/http"
	bookingmatching "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/matching"
	bookingrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/repositories"
	bookingreviews "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/reviews"
	bookingtelemetry "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/telemetry"
	bookingusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/usecases"
	bookingverification "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/verification"
	capabilities "cosmicforge/logistics/services/driver-service/taxi/internal/features/capabilities"
	fleetprovider "cosmicforge/logistics/services/driver-service/taxi/internal/features/fleetprovider"
	goods "cosmicforge/logistics/services/driver-service/taxi/internal/features/goods"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/managedexec"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/organizationproviders"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/privateexecution"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/restrictions"
	"cosmicforge/logistics/services/driver-service/taxi/internal/movement"

	identityhttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/identity/http"
	notificationhttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/notifications/http"
	operationshttp "cosmicforge/logistics/services/driver-service/taxi/internal/features/operations/http"

	"cosmicforge/logistics/services/driver-service/taxi/internal/apiresponse"
	"cosmicforge/logistics/services/driver-service/taxi/internal/idempotency"
	taxioutbox "cosmicforge/logistics/services/driver-service/taxi/internal/outbox"
	"cosmicforge/logistics/services/driver-service/taxi/internal/pricing"
	"cosmicforge/logistics/services/driver-service/taxi/internal/routing"

	"cosmicforge/logistics/services/driver-service/taxi/internal/features/analyticsproducer"
	taxisettlement "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/settlement"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/networkobserver"
	"cosmicforge/logistics/services/driver-service/taxi/internal/features/supportcontext"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/custodyops"
	"cosmicforge/logistics/shared/go/customerstanding"
	"cosmicforge/logistics/shared/go/events"
	"cosmicforge/logistics/shared/go/geo"
	"cosmicforge/logistics/shared/go/logging"
	"cosmicforge/logistics/shared/go/managedsettlement"
	"cosmicforge/logistics/shared/go/mediaclient"
	"cosmicforge/logistics/shared/go/networkanalytics"
	"cosmicforge/logistics/shared/go/notifications"
	"cosmicforge/logistics/shared/go/observability"
	"cosmicforge/logistics/shared/go/outboxmetrics"
	"cosmicforge/logistics/shared/go/phonenumber"
	"cosmicforge/logistics/shared/go/providercompat"
	"cosmicforge/logistics/shared/go/referralcontract"
	sharedrouting "cosmicforge/logistics/shared/go/routing"
	"cosmicforge/logistics/shared/go/serviceapp"
	"cosmicforge/logistics/shared/go/serviceauth"
	"cosmicforge/logistics/shared/go/supportcase"
	"cosmicforge/logistics/shared/go/verificationintake"
	"cosmicforge/logistics/shared/go/walletclient"
)

func Build(parent context.Context) *modhost.Module {
	// Released in reverse order once the host has stopped serving.
	var closers []func()

	cfg := config.Load()
	if err := cfg.Validate(); err != nil {
		logging.Fatal("configuration", "%v", err)
	}
	// Fail closed at startup, not at the first booking request: a malformed
	// TAXI_PROVISIONAL_RATES value must never let the service boot into a
	// state where every quote silently 500s.
	pricingRates, err := pricing.ParseRatesJSON(cfg.PricingRatesJSON)
	if err != nil {
		logging.Fatal("configuration", "%v", err)
	}
	var goodsPricing goods.PricingPolicy
	if cfg.TaxiGoodsDeliveryEnabled {
		goodsPricing, err = goods.ParsePricingPolicy(cfg.TaxiGoodsPricingJSON)
		if err != nil {
			logging.Fatal("configuration", "%v", err)
		}
	}
	logging.Notice("taxi-service", "migration=%t redis=%s", cfg.Migration, cfg.Redis.Addr)

	// ctx is cancelled when main returns (after serviceapp.Run exits on SIGTERM).
	// Background workers use this to stop cleanly.
	ctx, cancel := context.WithCancel(parent)
	closers = append(closers, cancel)

	var poolOptions []database.PoolOption
	if cfg.FleetMarketplaceFeedActive() {
		// Switches the taxi_bookings -> Fleet feed triggers (migration 029) on
		// for this service's own connections only.
		poolOptions = append(poolOptions, database.WithSessionSetting(database.FleetMarketplaceFeedSetting, "on"))
		logging.Notice("taxi-fleet", "Fleet marketplace request and trip feed enabled")
	}
	if cfg.ChatActive() {
		// Customer-driver chat (migration 032): booking moves open and close
		// the chats in the same transaction.
		poolOptions = append(poolOptions, database.WithSessionSetting(database.ChatFeedSetting, "on"))
		logging.Notice("taxi-chat", "customer-driver chat enabled")
	} else if cfg.CommunicationURL != "" || len(cfg.CommunicationSecret) > 0 {
		logging.Fatal("configuration", "TAXI_COMMUNICATION_URL and TAXI_COMMUNICATION_SECRET must be set together, with a secret of at least 32 bytes")
	}
	db, err := database.NewPool(ctx, cfg.DatabaseURL, poolOptions...)
	if err != nil {
		logging.Fatal("database", "create taxi database pool: %v", err)
	}
	closers = append(closers, func() { db.Close() })

	redisClient := redis.NewClient(&redis.Options{
		Addr:     cfg.Redis.Addr,
		Password: cfg.Redis.Password,
		DB:       cfg.Redis.DB,
	})
	closers = append(closers, func() { redisClient.Close() })

	// The notification queue is consumed by notification-service, so it lives on
	// whichever Redis that service reads — usually a different instance from our
	// own. Reuse the main client when both point at the same address so we do not
	// hold a second pool for nothing.
	notificationRedis := redisClient
	if cfg.NotificationRedis.Addr != cfg.Redis.Addr || cfg.NotificationRedis.DB != cfg.Redis.DB {
		notificationRedis = redis.NewClient(&redis.Options{
			Addr:     cfg.NotificationRedis.Addr,
			Password: cfg.NotificationRedis.Password,
			DB:       cfg.NotificationRedis.DB,
		})
		closers = append(closers, func() { notificationRedis.Close() })
		logging.Notice("notification-queue", "redis=%s", cfg.NotificationRedis.Addr)
	}
	// Always durable: intents go onto the Redis stream notification-service
	// consumes, so a downstream outage leaves them pending for retry rather
	// than dropping them. Redis is already a hard dependency of this service,
	// and this matches how hauling wires its own notifier.
	//
	// With notification-service absent entirely (local dev), entries simply
	// accumulate unread — the ride lifecycle is unaffected, since every
	// notify call is fire-and-forget by contract.
	rideNotifier := bookingclients.NewDurableRideNotifier(notificationRedis)

	logConnectivity(ctx, cfg.Redis.Addr, db, redisClient)

	if cfg.Migration {
		logging.Notice("migration", "mode enabled")
		migrationCtx, mcancel := context.WithTimeout(ctx, 30*time.Second)
		if err := database.ApplyMigrations(migrationCtx, db); err != nil {
			mcancel()
			logging.Fatal("migration", "apply taxi-service migrations: %v", err)
		}
		mcancel()
		logging.Success("migration", "applied successfully")
	}

	// ─── Repositories ─────────────────────────────────────────────────────────
	providerRepo := providerauthrepositories.NewPostgresProviderRepository(db)

	// Referral feed: new drivers (and, from the profile flow, completed
	// onboarding) are announced to referral-service in the transaction that
	// records them.
	var referralFeed *referralcontract.Feed
	if cfg.ReferralFeedEnabled {
		feed, feedErr := referralcontract.NewFeed(db, "driver-taxi-service", cfg.ReferralIdentityPepper)
		if feedErr != nil {
			logging.Fatal("referral-feed", "configure: %v", feedErr)
		}
		relay, relayErr := feed.Relay(cfg.ReferralServiceURL, cfg.ReferralServiceSecret, 10*time.Second, func(err error) {
			logging.Error("referral-feed", "relay: %v", err)
		})
		if relayErr != nil {
			logging.Fatal("referral-feed", "configure relay: %v", relayErr)
		}
		referralFeed = feed
		providerRepo.SetSignupAnnouncer(providerauthclients.NewReferralAnnouncer(feed))
		go func() { _ = relay.Run(ctx) }()
		// Announces each driver once they are fully approved.
		go func() {
			ticker := time.NewTicker(time.Minute)
			defer ticker.Stop()
			for {
				if _, err := feed.AnnounceApprovals(ctx, db, providerauthclients.TaxiApprovals, 100); err != nil {
					logging.Error("referral-feed", "approval sweep: %v", err)
				}
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
				}
			}
		}()
		logging.Success("referral-feed", "announcing new drivers to %s", cfg.ReferralServiceURL)
	} else {
		logging.Notice("referral-feed", "off (TAXI_REFERRAL_FEED_ENABLED=false): new drivers are not announced to referral-service")
	}
	_ = referralFeed
	sessionRepo := providerauthrepositories.NewPostgresRefreshSessionRepository(db)
	challengeStore := providerauthrepositories.NewRedisOTPChallengeRepository(redisClient)
	profileRepo := providerprofilerepositories.NewPostgresProfileRepository(db)
	vehicleRepo := providerprofilerepositories.NewPostgresVehicleRepository(db)

	// ─── Services ─────────────────────────────────────────────────────────────
	var fleetProviderContext providercompat.CorporateContextReader
	var fleetProviderClient *fleetprovider.Client
	// fleetProviderCompat is the concrete client, kept alongside the
	// interface because completed-work submission needs the full client, not
	// just the corporate-context read.
	var fleetProviderCompat *providercompat.Client
	if strings.TrimSpace(cfg.FleetServiceURL) != "" && len(cfg.FleetServiceSecret) > 0 {
		fleetProviderCompat = providercompat.NewClient(cfg.FleetServiceURL, cfg.FleetServiceCaller, cfg.FleetServiceSecret, cfg.FleetServiceTimeout)
		fleetProviderContext = fleetProviderCompat
		fleetProviderClient, _ = fleetprovider.NewClient(fleetprovider.Config{BaseURL: cfg.FleetServiceURL, ServiceName: cfg.FleetServiceCaller, Secret: cfg.FleetServiceSecret, Timeout: cfg.FleetServiceTimeout})
		logging.Notice("taxi-fleet", "corporate context client enabled url=%s", cfg.FleetServiceURL)
	}

	// Email login codes go through notification-service. Without its address
	// (local dev) codes only reach the driver as debug codes.
	var otpSender providerauthusecases.OTPSender
	if cfg.NotificationURL != "" && len(cfg.NotificationSecret) > 0 {
		otpSender = providerauthclients.NewEmailOTPSender(notifications.Client{
			BaseURL:     cfg.NotificationURL,
			ServiceName: "driver-taxi-service",
			Secret:      cfg.NotificationSecret,
		})
	}
	// Staging-only: reserved test numbers sign in with a fixed code.
	testLogin, err := sharedauth.ParseTestLogin(cfg.AppEnv, cfg.TestLoginPhones, cfg.TestLoginCode, phonenumber.NormalizeNigerianPhoneNumber)
	if err != nil {
		logging.Fatal("configuration", "TAXI_TEST_LOGIN_PHONES: %v", err)
	}
	if testLogin != nil {
		logging.Notice("test-login", "%d test numbers sign in with the fixed code", testLogin.Count())
	}
	authService := providerauthusecases.NewAuthService(providerauthusecases.Options{
		Providers:          providerRepo,
		Sessions:           sessionRepo,
		Challenges:         challengeStore,
		AccessTokenSecret:  cfg.ProviderTokenSecret,
		RefreshTokenSecret: cfg.ProviderRefreshSecret,
		OTPSecret:          cfg.ProviderOTPSecret,
		AccessTokenTTL:     cfg.AccessTokenTTL,
		RefreshTokenTTL:    cfg.RefreshTokenTTL,
		OTPTTL:             cfg.OTPTTL,
		OTPRateWindow:      cfg.OTPRateWindow,
		OTPMaxRequests:     cfg.OTPMaxRequests,
		OTPMaxAttempts:     cfg.OTPMaxAttempts,
		OTPDebug:           cfg.OTPDebug,
		TestLogin:          testLogin,
		CorporateContext:   fleetProviderContext,
		OTPSender:          otpSender,
	})

	profileService := providerprofileusecases.NewProfileService(profileRepo, vehicleRepo)

	// The tracking fix TTL is bound to the same clock as the online status key,
	// so a driver can never be matched from a position that has already aged out
	// of their availability.
	onlineTTL := time.Duration(cfg.ProviderOnlineTTL) * time.Second
	availabilityStore := availabilityrepositories.NewRedisAvailabilityStoreWithTTL(redisClient, onlineTTL)
	// X4 (Fleet gap 60-2): driver availability changes are recorded for
	// linked Fleet organizations in the transition transaction and relayed.
	platformEvents := startFleetPlatformEvents(ctx, cfg, db)
	operationalStateRepo := availabilityrepositories.NewPostgresOperationalStateRepository(db).WithPlatformEvents(platformEvents)
	marketRepo := marketrepositories.NewPostgresMarketRepository(db)
	// Taxi-owned administrative interventions (Admin Section 8). The gate
	// only reads Taxi's own overlay tables; with no recorded intervention it
	// admits exactly what the legacy gates admit.
	adminInterventionGate := admininterventions.NewGate(db)
	availabilityService := availabilityusecases.NewAvailabilityService(
		availabilityStore, operationalStateRepo, providerRepo, vehicleRepo, marketRepo, onlineTTL).
		WithAdminGate(adminInterventionGate).
		WithPresence(operationalStateRepo)
	// In the combined driver-service, a driver signed in once can use taxi,
	// and cannot be online here while online or working in another mode.
	if registry := driverlink.FromContext(ctx); registry != nil {
		availabilityService.WithOnlineGate(driverlink.Gate{Registry: registry, Line: driverlink.Taxi})
		registry.RegisterMode(driverlink.Taxi, taxiDriverMode{
			accounts:     providerauthrepositories.NewDriverAccounts(db),
			auth:         authService,
			availability: availabilityService,
		})
	}

	// Verify-only signer for passenger bearer tokens. customer-service mints
	// them; this service only checks them, so the secret must match
	// CUSTOMER_ACCESS_TOKEN_SECRET there.
	customerSigner := sharedauth.NewTokenSigner(cfg.CustomerTokenSecret)

	// routesFetcher is nil-safe: New reports ErrNotConfigured on every call
	// rather than panicking when TAXI_ROUTES_API_KEY is unset, so local dev
	// works without a Google Cloud key -- routingClient's haversine fallback
	// absorbs the resulting failures.
	routesFetcher := sharedrouting.New(cfg.RoutesAPIKey)
	googleRouting := routing.NewGoogleRoutingClient(routesFetcher)
	routingClient := routing.NewHaversineFallbackClient(googleRouting, 0, 0)
	var pricingProvider pricing.PricingClient = pricing.NewConfigPricingProvider(pricingRates, cfg.PricingRateVersion, routingClient)
	// Drivers' fuel price reports go to pricing whenever it is reachable,
	// whether or not shadow pricing is on.
	var fuelReporter fuelrelay.Reporter
	if fuelClient := pricingclient.New(pricingclient.Options{
		BaseURL: cfg.PricingURL, ServiceName: "driver-taxi-service", Secret: cfg.PricingSecret,
	}); fuelClient.Configured() {
		fuelReporter = fuelClient
	}
	if cfg.PricingShadowEnabled {
		central := pricingclient.New(pricingclient.Options{
			BaseURL: cfg.PricingURL, ServiceName: "driver-taxi-service", Secret: cfg.PricingSecret,
		})
		if central.Configured() {
			pricingProvider = pricing.NewShadowPricingClient(pricingProvider, central)
			logging.Success("pricing", "shadow pricing on: every quote is also priced by pricing-service for comparison")
		} else {
			logging.Notice("pricing", "TAXI_PRICING_SHADOW_ENABLED is set but TAXI_PRICING_URL or TAXI_PRICING_SECRET is empty: shadow pricing is off")
		}
	}

	// 24h mirrors the platform convention already documented in
	// internal/idempotency's own tests; no caller needs a key to outlive one
	// working day.
	idempotencyStore := idempotency.NewStore(db, 24*time.Hour)

	// Section 7: movement summaries for customer-service are written through
	// the outbox in the same transaction as each change (dark by default).
	metrics := observability.NewMetrics()
	movementWriter := &movement.Writer{Enabled: cfg.CustomerMovementEventsEnabled}
	capabilityService := capabilities.NewService(capabilities.NewRepository(db), capabilities.Flags{
		ServiceProductsEnabled:    cfg.ServiceProductsEnabled,
		CapabilityMatchingEnabled: cfg.CapabilityMatchingEnabled,
	}, metrics)
	bookingRepo := bookingrepositories.NewPostgresBookingRepository(db).WithMovementEvents(movementWriter).WithOperationalStates(operationalStateRepo)
	var riskStore bookingusecases.ScheduledRiskStore
	if cfg.ScheduledRiskMonitorEnabled {
		riskStore = bookingRepo
	}
	matcherLease := bookingmatching.NewMatcherLease(redisClient)
	pickupVerificationRepo := bookingverification.NewPostgresRepository(db)
	pickupVerifyRateLimiter := bookingverification.NewRateLimiter(redisClient)
	telemetryRepo := bookingtelemetry.NewPostgresRepository(db)
	reviewsRepo := bookingreviews.NewPostgresRepository(db)
	adminAuditRepo := adminaudit.NewPostgresRepository(db)
	// InstanceID identifies this process for the booking-level matcher lease
	// -- generated once at startup, stable for the process's lifetime,
	// unique across horizontally-scaled instances by construction (a fresh
	// UUID per process).
	instanceID := uuid.NewString()

	// Payments is left nil when unconfigured (no TAXI_PAYMENT_URL/_SECRET),
	// matching the same "disabled integration is a safe no-op" contract this
	// service already documents for TAXI_NOTIFICATION_URL/TAXI_ROUTES_API_KEY
	// -- see Options.Payments' own doc comment. Config.Validate already
	// requires both in production, so this branch only ever taken in local
	// dev without payment-wallet-service running.
	var paymentClient bookingusecases.PaymentClient
	var walletAuthority walletclient.Client
	if strings.TrimSpace(cfg.PaymentURL) != "" && len(cfg.PaymentSecret) > 0 {
		walletAuthority = walletclient.Client{
			BaseURL: cfg.PaymentURL, HTTPClient: &http.Client{Timeout: 10 * time.Second},
			ServiceName: bookingusecases.PaymentServiceName, Secret: cfg.PaymentSecret,
		}
		paymentClient = walletAuthority
		logging.Notice("taxi-payments", "wallet integration enabled url=%s", cfg.PaymentURL)
	} else {
		logging.Notice("taxi-payments", "wallet integration disabled (no TAXI_PAYMENT_URL/_SECRET) -- rides will not be charged")
	}

	// Section 12 (WAL-011). Taxi does not settle corporate work -- Fleet
	// resolves the compensation and instructs Wallet. What Taxi needs is a
	// definite answer about whether a completed job's money moved, so an
	// ambiguous completion is retried instead of assumed either way. Without
	// wallet credentials there is no way to ask, so no handoff is wired and
	// the completion is simply left for Fleet; that is the honest behaviour,
	// and it still never falls through to paying the driver directly.
	var managedHandoff bookingusecases.ManagedSettlementHandoff
	if strings.TrimSpace(cfg.PaymentURL) != "" && len(cfg.PaymentSecret) > 0 {
		managedHandoff = taxisettlement.New(managedsettlement.Client{
			BaseURL:     cfg.PaymentURL,
			ServiceName: bookingusecases.PaymentServiceName,
			Secret:      cfg.PaymentSecret,
			HTTPClient:  &http.Client{Timeout: 10 * time.Second},
		})
		logging.Notice("taxi-settlement", "managed settlement confirmation enabled url=%s", cfg.PaymentURL)
	} else if cfg.TaxiManagedSettlementEnabled {
		logging.Notice("taxi-settlement",
			"managed settlement isolation is on but wallet credentials are missing -- corporate completions will be left entirely to Fleet")
	}

	var productPolicy bookingusecases.ProductPolicySource
	if cfg.ServiceProductsEnabled {
		productPolicy = capabilityService
	}
	var customerContext bookingusecases.CustomerContextSource
	if cfg.CustomerContextEnabled {
		customerContext = &bookingclients.CustomerContextClient{BaseURL: cfg.CustomerServiceURL, ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret}
	}
	// Administrative account standing (customer-service owned). Off by
	// default; when on, every new customer booking asks customer-service live
	// and an unconfirmable standing refuses the booking (fail closed).
	var customerStandingGate *customerstanding.Gate
	if cfg.CustomerStandingEnforced {
		standingClient, standingErr := customerstanding.NewClient(customerstanding.Config{
			BaseURL: cfg.CustomerServiceURL, ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret,
		})
		if standingErr != nil {
			logging.Fatal("configuration", "TAXI_CUSTOMER_STANDING_ENFORCED: %v", standingErr)
		}
		customerStandingGate = customerstanding.NewGate(standingClient)
	}

	bookingService := bookingusecases.NewBookingService(bookingusecases.Options{
		Bookings: bookingRepo, Markets: marketRepo, Pricing: pricingProvider, OperationalState: operationalStateRepo,
		Availability: availabilityStore, Providers: providerRepo, Vehicles: vehicleRepo, Routes: routingClient,
		Lease: matcherLease, AdminGate: adminInterventionGate,
		Matching: bookingusecases.MatchingConfig{
			MatchTimeout:     time.Duration(cfg.BookingMatchTimeout) * time.Second,
			SearchWindow:     time.Duration(cfg.BookingSearchWindow) * time.Second,
			BaseRadiusKm:     cfg.MatchMaxRadiusKm,
			ExpandedRadiusKm: cfg.MatchExpandedRadiusKm,
			PollInterval:     time.Duration(cfg.MatchPollIntervalSeconds) * time.Second,
			InstanceID:       instanceID,
		},
		PickupVerifications: pickupVerificationRepo,
		VerifyRateLimiter:   pickupVerifyRateLimiter,
		Verification: bookingusecases.VerificationConfig{
			HandoverSecret: cfg.HandoverSecret,
			RateWindow:     cfg.PickupVerifyRateWindow,
			MaxAttempts:    cfg.PickupVerifyMaxAttempts,
		},
		Payments: paymentClient,
		Notifier: rideNotifier,
		// Section 8 corporate completion. All three are off by default; see
		// each flag's own doc comment in internal/config for what turning it
		// on actually changes.
		ManagedSettlement:    bookingusecases.ManagedSettlementConfig{Enabled: cfg.TaxiManagedSettlementEnabled},
		ManagedHandoff:       managedHandoff,
		CompletedWorkEnabled: cfg.TaxiFleetCompletedWorkEnabled,
		// Positions is the same Redis store used for matching candidates --
		// its repository-level Heartbeat(ctx, ProviderStatus) already
		// satisfies bookingusecases.PositionUpdater with no adapter, per
		// that interface's own doc comment.
		Telemetry: telemetryRepo,
		Positions: availabilityStore,
		TelemetryConfig: bookingtelemetry.Config{
			MaxSpeedKph:    cfg.TelemetryMaxSpeedKph,
			StaleThreshold: time.Duration(cfg.TelemetryStaleSeconds) * time.Second,
		},
		// OperationalHistory reuses the same repository instance Options.
		// OperationalState above already holds -- its StateAsOf/ListHistory
		// methods satisfy bookingusecases.OperationalHistoryLookup with no
		// adapter, same convention as Positions/availabilityStore.
		Reviews:            reviewsRepo,
		ReviewRevealWindow: cfg.ReviewRevealWindow,
		OperationalHistory: operationalStateRepo,
		Scheduling: bookingusecases.SchedulingConfig{
			LeadTime: time.Duration(cfg.ScheduleLeadMinutes) * time.Minute,
		},
		AdminAudit:     adminAuditRepo,
		Movement:       movementWriter,
		CapabilityGate: capabilityService,
		RiskStore:      riskStore,

		ProductPolicy:   productPolicy,
		CustomerContext: customerContext,

		CustomerStanding: customerStandingGate,
	})

	// Internal ops caller verification (phase B10) is nil when no
	// TAXI_SERVICE_SECRETS are configured -- operationshttp.
	// RegisterOperationsRoutes skips mounting the /internal group entirely
	// in that case, the same "disabled integration is a safe no-op"
	// contract this service already documents for TAXI_NOTIFICATION_URL/
	// TAXI_PAYMENT_URL. 5-minute clock skew matches the convention already
	// established for this exact verifier shape in driver-hauling-service.
	var opsVerifier *serviceauth.Verifier
	if strings.TrimSpace(cfg.ServiceSecrets) != "" {
		opsVerifier = serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute)
	}

	goodsRepo := goods.NewRepository(db).WithMovementEvents(movementWriter)
	var goodsSettlement goods.SettlementAuthority
	if strings.TrimSpace(cfg.PaymentURL) != "" && len(cfg.PaymentSecret) > 0 {
		goodsSettlement = goods.NewWalletAdapter(walletAuthority)
	}
	var goodsMedia goods.MediaAuthority
	// uploadService forwards driver documents and photos to media-file-service
	// under this service's credentials; nil when media is not configured.
	var uploadService *provideruploadsusecases.UploadService
	var taxiMediaClient *mediaclient.Client
	if strings.TrimSpace(cfg.MediaURL) != "" && strings.TrimSpace(cfg.MediaToken) != "" {
		taxiMediaClient = mediaclient.New(mediaclient.Config{
			BaseURL: cfg.MediaURL, ServiceName: "driver-taxi-service", Token: cfg.MediaToken,
			HTTPClient: &http.Client{Timeout: 10 * time.Second},
		})
		goodsMedia = goods.NewMediaAdapter(taxiMediaClient)
		uploadService = provideruploadsusecases.NewUploadService(taxiMediaClient)
	}
	// Fleet compliance restrictions propagated to Taxi. Fleet writes them
	// through /internal/restrictions (mounted below behind the Fleet
	// boundary); managed and private execution consult them so a restricted
	// driver, vehicle or organization is never given that organization's work.
	restrictionService := restrictions.New(db)

	// Fleet's private-execution authority (Section 8 TAX-012/013/014). The
	// engine and binder are the SAME booking service and repository every
	// independent ride uses, which is what keeps corporate work on the normal
	// taxi trip engine rather than a parallel one.
	managedExecService := managedexec.NewService(managedexec.Options{
		Repo:             managedexec.NewRepository(db),
		Engine:           bookingService,
		Binder:           bookingRepo,
		OperationalState: operationalStateRepo,
		Vehicles:         vehicleRepo,
		Corporate:        fleetProviderContext,
		AdminGate:        adminInterventionGate,
		Restrictions:     restrictionService,
		ReservationTTL:   cfg.TaxiFleetReservationTTL,
	})

	// Fleet's PRIVATE execution authority (Section 10). Distinct from the
	// managed-execution surface above: that one claims an existing passenger
	// booking for an organization, this one creates a corporate trip no
	// passenger ever requested. Both produce ordinary taxi bookings on the
	// ordinary engine.
	//
	// The acceptance verifier is what makes it safe. Taxi does not take the
	// request body's word that a provider agreed; it reads Fleet's own record
	// before creating anything.
	privateExecutionService := privateexecution.NewService(
		privateexecution.NewRepository(db),
		privateexecution.NewHTTPAcceptanceVerifier(cfg.FleetServiceURL, cfg.FleetServiceCaller,
			cfg.FleetServiceSecret, cfg.FleetServiceTimeout),
		taxiZoneResolver{repo: marketRepo},
		cfg.TaxiFleetPrivateExecutionEnabled,
		cfg.TaxiFleetKillSwitch,
	).WithRestrictions(restrictionService)

	goodsNotifier := goods.NewRedisNotificationAdapter(notifications.RedisPublisher{Client: notificationRedis})
	goodsService := goods.NewService(goods.Options{
		Repository: goodsRepo, Markets: marketRepo, Candidates: availabilityStore,
		Routing: routingClient, Settlement: goodsSettlement, Media: goodsMedia,
		Notifier: goodsNotifier, Pricing: goodsPricing, Enabled: cfg.TaxiGoodsDeliveryEnabled,
		HandoverSecret: cfg.TaxiGoodsHandoverSecret, QuoteTTL: cfg.TaxiGoodsQuoteTTL,
		ReceiverReadLimiter: journeyshare.RedisLimiter{Client: redisClient},
		MatchRadiusKM:       cfg.MatchMaxRadiusKm,
		Capabilities: goods.ExecutionFlags{
			CapabilityEnabled:     cfg.GoodsCapabilityEnabled,
			MultiPickupEnabled:    cfg.GoodsMultiPickupEnabled,
			SecureHandoverEnabled: cfg.GoodsSecureHandoverEnabled,
			CumulativeFitEnabled:  cfg.GoodsCumulativeFitEnabled,
			RecoveryEnabled:       cfg.RecoveryEnabled,
		},
		Policies:  capabilityService,
		Metrics:   metrics,
		Corporate: fleetProviderContext,
	})
	// ONE durable outbox, one worker, two destinations (Section 8 TAX-016).
	// Vendor lifecycle rows and Fleet completed-work rows share the same
	// leasing, backoff, dead-lettering and reconciliation machinery; the
	// router only decides where a claimed row is delivered. Building a second
	// outbox framework for Fleet would have duplicated all of that.
	taxiOutboxStore := taxioutbox.NewStore(db)
	var fleetCompletedWorkClient taxioutbox.CompletedWorkSubmitter
	if fleetCompletedWork := fleetProviderCompat; fleetCompletedWork != nil {
		fleetCompletedWorkClient = fleetCompletedWork
	}
	outboxRouter := taxioutbox.NewRouter(map[string]taxioutbox.Destination{
		taxioutbox.TargetVendor: taxioutbox.VendorClient{
			BaseURL: cfg.VendorURL, Secret: cfg.VendorSecret,
			HTTPClient: &http.Client{Timeout: 10 * time.Second},
		},
		taxioutbox.TargetFleet: taxioutbox.FleetCompletedWorkDestination{
			Client:  fleetCompletedWorkClient,
			Enabled: cfg.TaxiFleetCompletedWorkEnabled && fleetCompletedWorkClient != nil,
		},
		// Sections 11-12: open ride requests and organization-trip lifecycle
		// to Fleet's marketplace event ingestion. Rows exist only when the
		// feed is on; a disabled destination leaves any row queued rather
		// than dead-lettered.
		// Customer-driver chat events, written by the booking chat triggers
		// only while chat is configured.
		taxioutbox.TargetCommunication: taxioutbox.CommunicationDestination{
			BaseURL: cfg.CommunicationURL, ServiceName: "driver-taxi-service", Secret: cfg.CommunicationSecret,
			HTTPClient: &http.Client{Timeout: 10 * time.Second},
		},
		taxioutbox.TargetFleetMarketplace: taxioutbox.FleetMarketplaceEventDestination{
			BaseURL: cfg.FleetServiceURL, ServiceName: cfg.FleetServiceCaller, Secret: cfg.FleetServiceSecret,
			HTTPClient: &http.Client{Timeout: cfg.FleetServiceTimeout},
			Enabled:    cfg.FleetMarketplaceFeedActive(),
		},
		// Customer movement rows share the same durable outbox, worker,
		// leasing and backoff as the Vendor lifecycle and Fleet completed
		// work; the target is what keeps the three from ever being delivered
		// to each other.
		taxioutbox.TargetCustomer: movement.Destination{Deliverer: events.HTTPDeliverer{
			BaseURL: cfg.CustomerServiceURL, Path: events.CustomerMovementIngressPath, ServiceName: movement.SourceService,
			Secret: cfg.CustomerServiceSecret, HTTPClient: &http.Client{Timeout: 10 * time.Second},
		}},
		// Section 13: analytics copies of recovery, guarantee and outcome facts.
		// Section 14: recovery facts, told to the people they concern.
		taxioutbox.TargetNotification: taxioutbox.RecoveryNotificationDestination{
			Enabled:   cfg.RecoveryNotificationsEnabled,
			Publisher: notifications.RedisPublisher{Client: notificationRedis},
			Audience:  taxioutbox.PostgresAudience{DB: db},
		},
		taxioutbox.TargetAnalytics: taxioutbox.AnalyticsDestination{
			Enabled: cfg.AnalyticsEventsEnabled && cfg.AnalyticsURL != "" && len(cfg.AnalyticsSecret) > 0,
			Deliverer: events.HTTPDeliverer{
				BaseURL: cfg.AnalyticsURL, Path: networkanalytics.IngestPath, ServiceName: movement.SourceService,
				Secret: cfg.AnalyticsSecret, HTTPClient: &http.Client{Timeout: 10 * time.Second},
			},
		},
	})
	goodsOutboxPublisher := taxioutbox.NewPublisher(taxiOutboxStore, outboxRouter, "taxi-outbox-"+uuid.NewString())
	if err := goodsService.AssertDependencies(); err != nil {
		logging.Fatal("configuration", "%v", err)
	}

	// Outbox and reconciliation health, in the same metric names every other
	// service reports (OBS-006, OBS-007).
	//
	// Mounted at /outbox-metrics rather than /metrics because Taxi already
	// publishes booking and availability gauges at /metrics, and merging two
	// registries would mean one of them silently wins.
	//
	// The source descriptions live with the table's writer, where a test can
	// run them against the real migrated schema.
	taxiOutboxMetrics := outboxmetrics.NewReporter(db, taxioutbox.MetricsInterval,
		taxioutbox.MetricsSources()...).WithAuthToken(cfg.MetricsAuthToken)

	// Pickup and drop-off ETAs: road routes when TAXI_ROUTES_API_KEY is set,
	// otherwise a straight-line estimate at city car speeds.
	trackingReader := &customertracking.Postgres{DB: db, FreshFor: cfg.CustomerLocationFreshFor, ETA: &journeyshare.RouteEstimator{
		Client: routesFetcher, Mode: sharedrouting.TravelModeDrive,
		Fallback: journeyshare.StraightLineEstimator{SpeedKmh: 25, RoadFactor: 1.35},
	}}
	var adminReadSecret []byte
	var adminAccessPolicy *adminpolicy.Engine
	if cfg.AdminReadEnabled {
		encoded, readErr := os.ReadFile(cfg.AdminReadSecretFile)
		if readErr == nil {
			adminReadSecret, readErr = base64.RawURLEncoding.DecodeString(strings.TrimSpace(string(encoded)))
		}
		if readErr != nil || len(adminReadSecret) < 32 || len(adminReadSecret) > 128 {
			logging.Fatal("configuration", "Taxi admin reads require a dedicated base64url secret file (32–128 decoded bytes)")
		}
		var adminSchemaReady bool
		if readErr = db.QueryRow(ctx, `SELECT to_regclass('taxi_admin_read_audit') IS NOT NULL AND to_regclass('taxi_admin_read_nonces') IS NOT NULL AND to_regclass('taxi_admin_policy_revisions') IS NOT NULL`).Scan(&adminSchemaReady); readErr != nil || !adminSchemaReady {
			logging.Fatal("configuration", "Taxi admin read schema unavailable; apply owner migrations first")
		}
		adminAccessPolicy, readErr = adminpolicy.LoadFiles(cfg.AdminAccessPolicyFile, cfg.AdminAccessPolicyKeysFile, adminpolicyenv.Environment, time.Now())
		if readErr != nil && !errors.Is(readErr, adminpolicy.ErrBlocked) {
			logging.Fatal("configuration", "Taxi owner-approved access policy is invalid")
		}
		if adminAccessPolicy != nil {
			if readErr = adminpolicy.PinRevision(ctx, db, "taxi_admin_policy_revisions", adminAccessPolicy); readErr != nil {
				logging.Fatal("configuration", "Taxi access policy revision refused")
			}
		}
	}
	ownerAdmin, err := adminresources.Runtime(ctx, db)
	if err != nil {
		logging.Fatal("configuration", "Taxi owner resource configuration invalid")
	}
	// Admin Section 6: owner-signed coverage manifests + supply roster. Off
	// unless TAXI_ANALYTICS_PRODUCER_ENABLED (and _ROSTER_ENABLED) is true.
	if coverageProducer, err := analyticsproducer.Runtime(ctx, db, availabilityStore); err != nil {
		logging.Fatal("configuration", "Taxi analytics coverage producer configuration invalid")
	} else if coverageProducer != nil {
		go coverageProducer.Run(ctx, func(step string, err error) { logging.Error("taxi-analytics-coverage", "%s: %v", step, err) })
	}
	// Taxi owner command boundary (Admin Section 8). Both
	// TAXI_ADMIN_COMMAND_WRITES_ENABLED and TAXI_ADMIN_COMMAND_READBACK_ENABLED
	// default false; with both off no key, policy or schema is touched.
	taxiCommandSpec, _ := admincommand.ForOwner(adminresources.Owner)
	ownerCommands, err := admincommand.Runtime(ownerAdmin, taxiCommandSpec, &admininterventions.Executor{Availability: availabilityStore, Platform: platformEvents}, "TAXI")
	if err != nil {
		logging.Fatal("configuration", "Taxi owner command configuration invalid")
	}
	// HQ-approved ride cancellations (CANCEL_BOOKING) run through the booking
	// feature's own CancelByCustomer path once their decision commits.
	adminCancelWorker := &admincancel.Worker{DB: db, Cancel: bookingService.AdminCanceller(), Name: "taxi"}
	go adminCancelWorker.Run(ctx, 5*time.Second)
	opts := serviceapp.Options{
		RegisterRoot: func(root *gin.Engine) {
			if cfg.VerificationIntakeEnabled {
				(&verificationintake.Receiver{DB: db, Verifier: opsVerifier, Source: hqverification.Source, Applier: hqverification.Applier{}}).Register(root)
			}
			ownerAdmin.Register(root)
			ownerCommands.Register(root)
			taxiadminread.Register(root, db, adminReadSecret, cfg.AdminReadEnabled, adminAccessPolicy)
			customertracking.RegisterInternal(root, trackingReader, opsVerifier, redisClient, cfg.CustomerLiveLocationEnabled)
			goods.RegisterCustomerShare(root, goodsService, opsVerifier)
			if cfg.TaxiFleetEventsConsumerEnabled {
				registerFleetEventConsumer(root, serviceauth.ParseSecrets(cfg.ServiceSecrets)["fleet-partner-service"], db, restrictionService)
			}
		},
		Name:        "taxi-service",
		DefaultAddr: cfg.HTTPAddr,
		APIBase:     "/api/v1/taxi",
		Capabilities: []string{
			"taxi driver auth entry using shared auth helpers",
			"taxi driver profiles and vehicle records",
			"taxi ride bookings",
			"taxi driver matching",
			"taxi trip lifecycle",
			"taxi active-trip telemetry",
			"taxi two-way reviews and earnings insights",
			"feature-gated Vendor Commerce Taxi Goods delivery",
		},
		ReadyChecks: []func(context.Context) error{
			db.Ping,
			func(ctx context.Context) error { return redisClient.Ping(ctx).Err() },
		},
		Register: func(group *gin.RouterGroup) {
			customertracking.RegisterCustomer(group, trackingReader, customerSigner, cfg.CustomerLiveLocationEnabled)
			if opsVerifier != nil {
				// Section 15: Support's minimized read of a booking or goods
				// mission. It verifies its own caller -- support-dispute-service
				// only -- and answers only about a job the complainant is on.
				supportcase.RegisterContextRoute(group, opsVerifier, supportcontext.NewProjector(db))
				custodyops.RegisterInternal(group, custodyops.NewRepository(db, "TAXI_GOODS"), opsVerifier,
					custodyops.MediaFileAuthorizer{Client: taxiMediaClient, AllowedOwners: map[string]struct{}{"driver-taxi-service": {}, "vendor-service": {}}},
					custodyops.Policy{}, []string{"vendor-service", "operations-service"})
			}
			custodyops.RegisterProvider(group, custodyops.NewRepository(db, "TAXI_GOODS"), authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)
			providerauthhttp.RegisterProviderAuthRoutes(group, authService, cfg.OTPDebug)
			if cfg.ChatActive() {
				// The driver's chats and calls with customers and fleets.
				driverchat.Register(
					group.Group("/provider/chat", sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)),
					&driverchat.Service{
						Client: commcontract.Client{BaseURL: cfg.CommunicationURL, ServiceName: "driver-taxi-service", Secret: cfg.CommunicationSecret,
							HTTPClient: &http.Client{Timeout: 15 * time.Second}},
						ActorType: commcontract.ActorTaxi,
						Admit:     taxiChatAdmit(providerRepo, sessionRepo),
					},
					taxiChatWho)
			}
			group.Group("/provider", sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)).
				POST(fuelrelay.Path, fuelrelay.Handler(fuelReporter, providerSubject))
			providerprofilehttp.RegisterProfileRoutes(group, profileService, authService.AccessSigner())
			provideruploadshttp.RegisterUploadRoutes(group, uploadService, authService.AccessSigner())
			availabilityhttp.RegisterAvailabilityRoutes(group, availabilityService,
				authService.AccessSigner(), customerSigner, cfg.MatchMaxRadiusKm)
			// Passengers reach drivers by in-app chat and calls, never their number.
			bookingService.UseInAppContact(cfg.ChatActive())
			bookinghttp.RegisterBookingRoutes(group, bookingService, authService.AccessSigner(), customerSigner, idempotencyStore,
				apiresponse.ProviderFinancialPrivacy(fleetProviderContext, cfg.TaxiTypedFinancialVisibilityEnabled))
			fleetprovider.RegisterRoutes(group, authService.AccessSigner(), fleetprovider.NewHandler(fleetProviderClient, fleetProviderContext, cfg.TaxiFleetProviderWorkEnabled))
			operationshttp.RegisterOperationsRoutes(group, bookingService, opsVerifier)
			goods.RegisterRoutes(group, goodsService, opsVerifier, authService.AccessSigner(), cfg.TaxiFleetProviderWorkEnabled)
			goods.RegisterReceiverRoutes(group, goodsService, customerSigner)
			// Fleet's private-execution authority calls INTO taxi here. Both
			// surfaces stay unmounted unless an internal caller is trusted
			// and the integration is switched on (Section 8 TAX-028).
			managedexec.RegisterRoutes(group,
				managedexec.NewHandler(managedExecService, cfg.TaxiFleetManagedExecutionEnabled, cfg.TaxiFleetExecutionCallers),
				opsVerifier)
			managedexec.RegisterReconciliationRoutes(group,
				managedexec.NewReconciliationHandler(taxiOutboxStore, cfg.TaxiFleetExecutionCallers),
				opsVerifier)
			privateexecution.Register(group,
				privateexecution.NewHandler(privateExecutionService, cfg.TaxiFleetExecutionCallers),
				opsVerifier)
			// FLEET-10.2: Fleet resolves drivers, requests
			// organization-sponsored accounts and asks for associations
			// here; the driver accepts or declines from their own app and
			// Fleet reads the decision back. The private half mounts only
			// when an internal caller is trusted.
			orgProviderRepo := organizationproviders.NewRepository(db)
			orgProviders := organizationproviders.NewHandler(organizationproviders.NewService(orgProviderRepo,
				organizationproviders.Flags{
					Enabled:    cfg.TaxiOrganizationProvidersEnabled,
					KillSwitch: cfg.TaxiOrganizationProvidersKillSwitch || cfg.TaxiFleetKillSwitch,
				}))
			organizationproviders.RegisterInternal(group.Group("/internal/organization-providers"), orgProviders,
				organizationproviders.Boundary(opsVerifier, cfg.TaxiFleetExecutionCallers, orgProviderRepo)...)
			// Fleet compliance-restriction authority: the same Fleet
			// boundary (HMAC v2, caller allowlist, durable nonce). Unmounted
			// when no internal caller is trusted.
			restrictions.Register(group.Group("/internal/restrictions"), restrictionService,
				organizationproviders.Boundary(opsVerifier, cfg.TaxiFleetExecutionCallers, orgProviderRepo)...)
			organizationproviders.RegisterProvider(group.Group("/provider/organization-associations"), orgProviders,
				organizationproviders.ClaimsProviderID,
				sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService))
			// Closes baseline spec finding 3.3 (phase B11): the last piece
			// needed before support-dispute-service can resolve a taxi
			// driver's identity for a complaint/dispute, the same way it
			// already does for hauling/dispatch.
			identityhttp.RegisterIdentityRoutes(group, authService, opsVerifier)
			// Notification proxy for the driver and passenger apps (feed,
			// realtime token, device registration). Skipped when
			// TAXI_NOTIFICATION_URL is unset, in which case both apps fall
			// back to polling.
			notificationhttp.RegisterNotificationRoutes(
				group,
				notifications.Client{
					BaseURL:     cfg.NotificationURL,
					ServiceName: "driver-taxi-service",
					Secret:      cfg.NotificationSecret,
				},
				authService.AccessSigner(),
				customerSigner,
			)
			capabilities.RegisterRoutes(group, capabilityService, authService.AccessSigner(), customerSigner, opsVerifier, strings.Split(cfg.CapabilityInternalCallers, ","))
			// C6: with HQ verification active, HQ decides drivers; the local
			// approve route stays off unless explicitly kept on.
			if cfg.ProviderLocalApprovalEnabled {
				providerapprovalhttp.RegisterRoutes(group, providerapprovalusecases.NewService(providerapprovalrepositories.NewPostgresRepository(db)), opsVerifier)
			}
			if opsVerifier != nil {
				group.GET("/internal/metrics", serviceauth.Middleware(opsVerifier), func(c *gin.Context) {
					c.String(http.StatusOK, metrics.Render()+taxiOutboxMetrics.Render()+journeyshare.Render())
				})
			}
		},
		// Every worker below runs against serviceapp.Run's own
		// signal-derived context and is waited on before shutdown completes
		// -- see that package's own Workers doc comment. Each sweeps once
		// immediately on start, then on its own interval, matching the
		// "sweep-on-start, then tick" shape already established across this
		// platform (see project memory's Go goroutine patterns note).
		Workers: []func(context.Context) error{
			func(ctx context.Context) error {
				// C6: completed driver submissions and new vehicles go to the
				// HQ verification inbox.
				if !cfg.HQVerificationActive() {
					if cfg.VerificationIntakeEnabled {
						log.Printf("TAXI_VERIFICATION_INTAKE_ENABLED is set but TAXI_VERIFICATION_INTAKE_URL/SECRET are missing; HQ verification intake is inactive")
					}
					return nil
				}
				return verificationintake.Run(ctx, hqverification.NewSweeper(db), &verificationintake.Worker{DB: db, Notices: verificationintake.NewNoticeClient(cfg.NotificationURL, verificationintake.SourceTaxi, cfg.NotificationSecret), Owner: "taxi-verification-intake",
					Client: &verificationintake.Client{BaseURL: cfg.VerificationIntakeURL, Caller: verificationintake.SourceTaxi, Secret: []byte(cfg.VerificationIntakeSecret)}}, 15*time.Second)
			},
			taxiOutboxMetrics.Run,
			func(ctx context.Context) error {
				bookingService.RunScheduledDispatchWorker(ctx, 30*time.Second)
				return nil
			},
			func(ctx context.Context) error {
				// staleAfter = SearchWindow + MatchTimeout + a buffer: a
				// booking still pending_match/awaiting_acceptance well past
				// its own full search cycle is more likely orphaned by a
				// crash than genuinely still being searched.
				staleAfter := time.Duration(cfg.BookingSearchWindow+cfg.BookingMatchTimeout+60) * time.Second
				bookingService.RunMatchRecoveryWorker(ctx, 30*time.Second, staleAfter)
				return nil
			},
			func(ctx context.Context) error {
				bookingService.RunAutoCompleteWorker(ctx, 5*time.Minute, 30*time.Minute)
				return nil
			},
			func(ctx context.Context) error {
				if cfg.TaxiGoodsDeliveryEnabled {
					goodsService.RunSettlementWorker(ctx, time.Minute)
				}
				return nil
			},
			func(ctx context.Context) error {
				if cfg.TaxiGoodsDeliveryEnabled {
					goodsService.RunRecoveryWorker(ctx, 30*time.Second)
				}
				return nil
			},
			func(ctx context.Context) error {
				// The single outbox worker now drains BOTH destinations, so
				// it must run whenever either is live -- gating it on Taxi
				// Goods alone would have left Fleet completed-work rows
				// undelivered in a deployment that runs corporate taxi work
				// without Commerce.
				//
				// Section 13/14: analytics and recovery-notification rows ride
				// the same worker, so either of those flags needs it too.
				// Sections 11-12: the Fleet marketplace feed rides it too.
				if cfg.TaxiGoodsDeliveryEnabled || cfg.TaxiFleetCompletedWorkEnabled ||
					cfg.AnalyticsEventsEnabled || cfg.RecoveryNotificationsEnabled ||
					cfg.FleetMarketplaceFeedActive() {
					goodsOutboxPublisher.Run(ctx, time.Second)
				}
				return nil
			},
			func(ctx context.Context) error {
				// Section 13: supply and demand observed from the matcher's
				// own online set once per bucket; only alongside delivery.
				if cfg.AnalyticsEventsEnabled && cfg.AnalyticsURL != "" && len(cfg.AnalyticsSecret) > 0 {
					(&networkobserver.Observer{DB: db, Online: availabilityStore}).Run(ctx)
				}
				return nil
			},
			func(ctx context.Context) error {
				// Backfill and reconciliation. It republishes only movements
				// customer-service is missing or behind on, so a first run
				// backfills history and later runs are a safety net that
				// cannot flood the consumer.
				if cfg.CustomerMovementEventsEnabled {
					(&movement.Reconciler{
						Pool: db, Writer: movementWriter, Metrics: metrics,
						Reader: &movement.CustomerProjectionClient{
							BaseURL: cfg.CustomerServiceURL, ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret,
						},
					}).Run(ctx, 5*time.Minute)
				}
				return nil
			},
			func(ctx context.Context) error {
				if cfg.ScheduledRiskMonitorEnabled {
					bookingService.RunScheduledRiskMonitor(ctx, time.Minute, 2*time.Hour)
				}
				return nil
			},
		},
	}
	engine := serviceapp.NewRouter(opts)
	return &modhost.Module{
		Name:    "taxi",
		Handler: engine,
		Routes:  modhost.GinRoutes(engine),
		Workers: opts.Workers,
		Close: func() {
			for i := len(closers) - 1; i >= 0; i-- {
				closers[i]()
			}
		},
	}
}

func logConnectivity(ctx context.Context, redisAddr string, db interface{ Ping(context.Context) error }, redisClient interface {
	Ping(context.Context) *redis.StatusCmd
}) {
	pingCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()

	if err := db.Ping(pingCtx); err != nil {
		logging.Error("database", "connectivity check failed: %v", err)
	} else {
		logging.Success("database", "connected")
	}

	if err := redisClient.Ping(pingCtx).Err(); err != nil {
		logging.Error("redis", "failed addr=%s err=%v", redisAddr, err)
	} else {
		logging.Success("redis", "connected addr=%s", redisAddr)
	}
}

// taxiZoneResolver adapts the markets repository to the private-execution
// feature's two-field zone view.
//
// The adapter exists so privateexecution depends on a shape rather than on the
// markets feature. A private execution needs exactly two facts about a zone --
// which zone, which market -- and importing the whole feature to get them would
// tie a Fleet integration to every future change in market modelling.
type taxiZoneResolver struct {
	repo marketrepositories.MarketRepository
}

func (r taxiZoneResolver) ResolveZone(ctx context.Context, point geo.Point) (privateexecution.Zone, error) {
	zone, err := r.repo.ResolveZone(ctx, point)
	if err != nil {
		return privateexecution.Zone{}, err
	}
	return privateexecution.Zone{ID: zone.ID, MarketID: zone.MarketID}, nil
}

// providerSubject is the signed-in driver's id.
func providerSubject(c *gin.Context) (string, bool) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		return "", false
	}
	return claims.Subject, true
}

// registerFleetEventConsumer mounts the Section 61 receiver (W8) at the root:
// Fleet eligibility events are written into the restriction projection the
// managed-execution and private-execution gates already consult.
func registerFleetEventConsumer(root *gin.Engine, fleetSecret []byte, db fleetevents.Querier, restrictionService *restrictions.Service) {
	inbox, err := fleetevents.NewInbox(db, "taxi_fleet_event_inbox")
	if err != nil {
		logging.Fatal("fleet events", "%v", err)
	}
	handler, err := fleetevents.NewHandler("driver-taxi-service", inbox,
		fleetevents.RestrictionProcessor("TAXI", restrictionService.FleetEventApplier()))
	if err != nil {
		logging.Fatal("fleet events", "%v", err)
	}
	fleetevents.Register(root, serviceauth.Secrets{fleetevents.Producer: fleetSecret}, handler)
}

// startFleetPlatformEvents returns the platform-event producer and runs its
// signed relay when TAXI_FLEET_PLATFORM_EVENTS_ENABLED is on; otherwise nil.
func startFleetPlatformEvents(ctx context.Context, cfg config.Config, db *pgxpool.Pool) *fleetevents.PlatformOutbox {
	if !cfg.TaxiFleetPlatformEventsEnabled {
		logging.Notice("fleet-platform-events", "off (TAXI_FLEET_PLATFORM_EVENTS_ENABLED=false)")
		return nil
	}
	producer, err := fleetevents.NewPlatformOutbox(cfg.FleetServiceCaller, "taxi_fleet_platform_outbox", "taxi_fleet_platform_event_versions")
	if err != nil {
		logging.Fatal("fleet-platform-events", "configure: %v", err)
	}
	relay, err := producer.Relay(db, cfg.FleetServiceURL, cfg.FleetServiceSecret, cfg.FleetServiceTimeout, func(err error) {
		logging.Error("fleet-platform-events", "relay: %v", err)
	})
	if err != nil {
		logging.Fatal("fleet-platform-events", "configure relay: %v", err)
	}
	go func() { _ = relay.Run(ctx) }()
	logging.Success("fleet-platform-events", "relaying driver availability to %s", cfg.FleetServiceURL)
	return producer
}
