package app

import (
	"context"
	haulchat "cosmicforge/logistics/services/driver-service/hauling/internal/features/chat"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/customershare"
	haulingobservability "cosmicforge/logistics/services/driver-service/hauling/internal/observability"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/commcontract/driverchat"
	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/journeyshare"
	"github.com/jackc/pgx/v5/pgxpool"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/redis/go-redis/v9"

	"cosmicforge/logistics/services/driver-service/hauling/internal/config"
	"cosmicforge/logistics/services/driver-service/hauling/internal/database"

	availabilityhttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/http"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/repositories"
	availabilityusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/usecases"

	bookingclients "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/clients"
	bookinghttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/http"
	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	bookingpayments "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/payments"
	bookingrepo "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/repositories"
	bookingusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/usecases"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/movement"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/networkevents"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/networkobserver"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/recovery"
	sharedevents "cosmicforge/logistics/shared/go/events"
	"cosmicforge/logistics/shared/go/networkanalytics"

	haulingcommercemission "cosmicforge/logistics/services/driver-service/hauling/internal/features/commercemission"
	haulingcommercequote "cosmicforge/logistics/services/driver-service/hauling/internal/features/commercequote"
	fleetauthority "cosmicforge/logistics/services/driver-service/hauling/internal/features/fleetauthority"
	identityhttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/identity/http"
	notificationhttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/notifications/http"
	privateexecution "cosmicforge/logistics/services/driver-service/hauling/internal/features/privateexecution"
	providerassignments "cosmicforge/logistics/services/driver-service/hauling/internal/features/providerassignments"
	restrictions "cosmicforge/logistics/services/driver-service/hauling/internal/features/restrictions"

	providerauthclients "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/clients"
	providerauthhttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/http"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/repositories"
	providerauthusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/usecases"

	"cosmicforge/logistics/services/driver-service/hauling/internal/features/hqverification"
	providerapprovalhttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_approval/http"
	providerapprovalrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_approval/repositories"
	providerapprovalusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_approval/usecases"
	providerprofilehttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/http"
	providerprofilerepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/repositories"
	providerprofileusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/usecases"
	provideruploadshttp "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_uploads/http"
	provideruploadsusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_uploads/usecases"

	"cosmicforge/logistics/services/driver-service/hauling/internal/apiresponse"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/admincommands"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/adminresources"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/analyticsproducer"
	haulingsettlement "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/settlement"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/completedwork"
	"cosmicforge/logistics/shared/go/admincommand"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/commercemission"
	"cosmicforge/logistics/shared/go/commercequote"
	"cosmicforge/logistics/shared/go/custodyops"
	"cosmicforge/logistics/shared/go/customerstanding"
	"cosmicforge/logistics/shared/go/events"
	"cosmicforge/logistics/shared/go/fleetproviderwork"
	"cosmicforge/logistics/shared/go/logging"
	"cosmicforge/logistics/shared/go/managedsettlement"
	"cosmicforge/logistics/shared/go/mediaclient"
	"cosmicforge/logistics/shared/go/notifications"
	"cosmicforge/logistics/shared/go/outboxmetrics"
	"cosmicforge/logistics/shared/go/phonenumber"
	"cosmicforge/logistics/shared/go/pricingclient"
	"cosmicforge/logistics/shared/go/pricingclient/fuelrelay"
	"cosmicforge/logistics/shared/go/providercompat"
	"cosmicforge/logistics/shared/go/referralcontract"
	"cosmicforge/logistics/shared/go/routing"
	"cosmicforge/logistics/shared/go/serviceapp"
	"cosmicforge/logistics/shared/go/serviceauth"
	"cosmicforge/logistics/shared/go/verificationintake"
)

func Build(parent context.Context) *modhost.Module {
	// Released in reverse order once the host has stopped serving.
	var closers []func()

	cfg := config.Load()
	if err := cfg.Validate(); err != nil {
		logging.Fatal("configuration", "%v", err)
	}
	logging.Notice("hauling-service", "migration=%t redis=%s", cfg.Migration, cfg.Redis.Addr)

	// ctx is cancelled when main returns (after serviceapp.Run exits on SIGTERM).
	// Background goroutines (auto-complete worker) use this to stop cleanly.
	ctx, cancel := context.WithCancel(parent)
	closers = append(closers, cancel)

	var poolOptions []database.PoolOption
	if cfg.FleetMarketplaceFeedActive() {
		// Switches the haulage_bookings feed triggers (migration 034) on for
		// this service's own connections only.
		poolOptions = append(poolOptions, database.WithSessionSetting(database.FleetMarketplaceFeedSetting, "on"))
		logging.Notice("hauling-service", "Fleet marketplace request feed enabled")
	}
	if cfg.ChatActive() {
		// Customer-driver chat (migration 037): booking moves open and close
		// the chats in the same transaction.
		poolOptions = append(poolOptions, database.WithSessionSetting(database.ChatFeedSetting, "on"))
		logging.Notice("hauling-service", "customer-driver chat enabled")
	} else if cfg.CommunicationURL != "" || len(cfg.CommunicationSecret) > 0 {
		logging.Fatal("configuration", "HAULING_COMMUNICATION_URL and HAULING_COMMUNICATION_SECRET must be set together, with a secret of at least 32 bytes")
	}
	db, err := database.NewPool(ctx, cfg.DatabaseURL, poolOptions...)
	if err != nil {
		logging.Fatal("database", "create hauling database pool: %v", err)
	}
	// Customers reach drivers by in-app chat and calls, never their number.
	bookinghttp.InAppContact = cfg.ChatActive()
	if cfg.ChatActive() {
		// Delivers the booking chat events to communication-service.
		go (&haulchat.OutboxWorker{DB: db, URL: cfg.CommunicationURL, Secret: cfg.CommunicationSecret}).Run(ctx)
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

	logConnectivity(ctx, cfg.DatabaseURL, cfg.Redis.Addr, db, redisClient)

	if cfg.Migration {
		logging.Notice("migration", "mode enabled")
		migrationCtx, mcancel := context.WithTimeout(ctx, 30*time.Second)
		if err := database.ApplyMigrations(migrationCtx, db); err != nil {
			mcancel()
			logging.Fatal("migration", "apply hauling-service migrations: %v", err)
		}
		mcancel()
		logging.Success("migration", "applied successfully")
	}

	// ─── Repositories ─────────────────────────────────────────────────────────
	providerRepo := providerauthrepositories.NewPostgresProviderRepository(db)

	// Referral feed: providers who sign up themselves (and, from the profile
	// flow, their completed onboarding) are announced to referral-service in
	// the transaction that records them.
	var referralFeed *referralcontract.Feed
	if cfg.ReferralFeedEnabled {
		feed, feedErr := referralcontract.NewFeed(db, "driver-hauling-service", cfg.ReferralIdentityPepper)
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
		// Announces each provider once they are fully approved. Approval in
		// hauling is onboarding_status 'complete' on an active, self-registered
		// provider (fleet-created drivers are outside the personal programme).
		go func() {
			ticker := time.NewTicker(time.Minute)
			defer ticker.Stop()
			for {
				if _, err := feed.AnnounceApprovals(ctx, db, providerauthclients.HaulingApprovals, 100); err != nil {
					logging.Error("referral-feed", "approval sweep: %v", err)
				}
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
				}
			}
		}()
		logging.Success("referral-feed", "announcing new providers to %s", cfg.ReferralServiceURL)
	} else {
		logging.Notice("referral-feed", "off (HAULING_REFERRAL_FEED_ENABLED=false): new providers are not announced to referral-service")
	}
	_ = referralFeed
	sessionRepo := providerauthrepositories.NewPostgresRefreshSessionRepository(db)
	challengeStore := providerauthrepositories.NewRedisOTPChallengeRepository(redisClient)
	profileRepo := providerprofilerepositories.NewPostgresProfileRepository(db)
	truckRepo := providerprofilerepositories.NewPostgresTruckRepository(db)
	// Shared multi-manifest custody: a commerce haulage's vendor manifests are
	// collected and delivered through the same ledger Dispatch and Taxi use.
	bookingRepo := bookingrepo.NewPostgresBookingRepository(db).WithCustody(custodyops.NewRepository(db, "HAULING"))

	// ─── Auth service ──────────────────────────────────────────────────────────
	var membershipReader providercompat.Reader
	// fleetCompat is the concrete Fleet client. It backs three distinct
	// consumers: the legacy membership-summary read, the CANONICAL Section 7
	// corporate-context read, and canonical completed-work submission. One
	// client, because all three speak to the same service with the same
	// credentials.
	var fleetCompat *providercompat.Client
	var fleetCorporateContext providercompat.CorporateContextReader
	var fleetProviderWorkClient *fleetproviderwork.Client
	if strings.TrimSpace(cfg.FleetServiceURL) != "" && len(cfg.FleetServiceSecret) > 0 {
		fleetCompat = providercompat.NewClient(cfg.FleetServiceURL, cfg.FleetServiceCaller,
			cfg.FleetServiceSecret, cfg.FleetServiceTimeout)
		fleetCorporateContext = fleetCompat
		fleetProviderWorkClient, _ = fleetproviderwork.NewClient(fleetproviderwork.Config{
			BaseURL:         cfg.FleetServiceURL,
			ServiceName:     cfg.FleetServiceCaller,
			Secret:          cfg.FleetServiceSecret,
			ProviderService: providerauthusecases.ServiceCategory,
			Timeout:         cfg.FleetServiceTimeout,
		})
	}
	if cfg.ProviderOrganizationModeEnabled && fleetCompat != nil {
		membershipReader = fleetCompat
	}
	// Email login codes go through notification-service. Without its address
	// (local dev) codes only reach the driver as debug codes.
	var otpSender providerauthusecases.OTPSender
	if cfg.NotificationURL != "" && len(cfg.NotificationSecret) > 0 {
		otpSender = providerauthclients.NewEmailOTPSender(notifications.Client{
			BaseURL:     cfg.NotificationURL,
			ServiceName: "driver-hauling-service",
			Secret:      cfg.NotificationSecret,
		})
	}
	// Staging-only: reserved test numbers sign in with a fixed code.
	testLogin, err := sharedauth.ParseTestLogin(cfg.AppEnv, cfg.TestLoginPhones, cfg.TestLoginCode, phonenumber.NormalizeNigerianPhoneNumber)
	if err != nil {
		logging.Fatal("configuration", "HAULING_TEST_LOGIN_PHONES: %v", err)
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
		MembershipReader:   membershipReader,
		CorporateContext:   fleetCorporateContext,
		ProviderService:    cfg.FleetServiceCaller,
		OTPSender:          otpSender,
	})

	// customerSigner verifies customer bearer tokens (read-only; same secret as customer-service).
	customerSigner := sharedauth.NewTokenSigner(cfg.CustomerTokenSecret)

	// ─── Profile service ───────────────────────────────────────────────────────
	profileService := providerprofileusecases.NewProfileService(profileRepo, truckRepo)

	// ─── Availability service ──────────────────────────────────────────────────
	// routesClient is nil unless HAULING_ROUTES_API_KEY is set. Route geometry
	// is optional everywhere it is used.
	routesClient := routing.New(cfg.RoutesAPIKey)
	if routesClient == nil {
		logging.Notice("routing", "disabled (HAULING_ROUTES_API_KEY unset) - trip maps and progress fall back to straight lines")
	}

	onlineTTL := time.Duration(cfg.ProviderOnlineTTL) * time.Second
	// The live-tracking index expires fixes on the same clock the availability
	// keys use, so a provider can never be matchable from a position that has
	// already aged out of their status key.
	availabilityStore := availabilityrepositories.NewRedisAvailabilityStoreWithTTL(redisClient, onlineTTL)
	shareService := &customershare.Service{DB: db, Points: journeyshare.BoundPointStore{Client: redisClient, Namespace: "HAULING"}}
	restrictionService := restrictions.New(db)
	// X4 (Fleet gap 60-2): availability and verification changes of providers
	// linked to a Fleet organization are recorded in the changing transaction
	// and relayed to Fleet's platform-events ingest.
	platformEvents := startFleetPlatformEvents(ctx, cfg, db)
	profileRepo.WithPlatformEvents(platformEvents)
	availService := availabilityusecases.NewAvailabilityServiceWithAuthority(availabilityStore, truckRepo, onlineTTL, availabilityrepositories.NewPostgresAuthorityStore(db).WithPlatformEvents(platformEvents)).WithRestrictionGate(restrictionService)
	// In the combined driver-service, a driver signed in once can use
	// hauling, and cannot be online here while online or working in another
	// mode.
	if registry := driverlink.FromContext(ctx); registry != nil {
		availService.WithOnlineGate(driverlink.Gate{Registry: registry, Line: driverlink.Hauling})
		registry.RegisterMode(driverlink.Hauling, haulingDriverMode{
			accounts:     providerauthrepositories.NewDriverAccounts(db),
			auth:         authService,
			availability: availService,
		})
	}
	availService.WithJourneyRecorder(shareService.Record)

	// ─── Booking service ───────────────────────────────────────────────────────
	// bookingNotifier sends booking-lifecycle notifications via notification-service.
	// Incomplete configuration produces a delivery error; it never reports a
	// fabricated notification success.
	bookingNotifier := bookingclients.NewDurableBookingNotifier(notificationRedis)

	// paymentClient binds booking fares to payment-wallet-service. When
	// HAULING_PAYMENT_URL/SECRET are unset payment-required paths fail closed.
	var paymentClient bookingusecases.PaymentClient
	var commerceSettlement bookingusecases.CommerceDeliverySettlementAuthority
	if cfg.PaymentURL != "" && len(cfg.PaymentSecret) > 0 {
		walletPayments := bookingpayments.NewWalletPaymentClient(cfg.PaymentURL, "driver-hauling-service", cfg.PaymentSecret).
			// Section 17: the settlement guard justifies a late rebind with the
			// recovery case that made the booking's provider its provider.
			WithRecoveryCases(recovery.NewRepository(db).CaseForReplacement)
		paymentClient = walletPayments
		commerceSettlement = walletPayments
	}

	// Section 12 (WAL-013). Hauling never settles corporate work -- Fleet
	// resolves the compensation and instructs Wallet. The handoff's only job
	// is to find out whether that money moved, so an ambiguous completion is
	// visible rather than assumed. Without wallet credentials there is nothing
	// to ask, so no handoff is wired and the completion is left to Fleet.
	var managedHandoff bookingusecases.ManagedSettlementHandoff
	if strings.TrimSpace(cfg.PaymentURL) != "" && len(cfg.PaymentSecret) > 0 {
		managedHandoff = haulingsettlement.New(managedsettlement.Client{
			BaseURL:     cfg.PaymentURL,
			ServiceName: "driver-hauling-service",
			Secret:      cfg.PaymentSecret,
			HTTPClient:  &http.Client{Timeout: 10 * time.Second},
		})
	}

	// Section 9 capability matching. Built unconditionally: the provider
	// capability endpoints are how a fleet gets surveyed, and a deployment
	// that could not record capability until matching was enabled could never
	// reach the completeness needed to enable it.
	capability := buildCapabilityWiring(cfg, db, availabilityStore, bookingclients.NewDurableQueue(notificationRedis))

	// Administrative account standing (customer-service owned). Off by
	// default; when on, every new customer booking asks customer-service live
	// and an unconfirmable standing refuses the booking (fail closed).
	var customerStandingGate *customerstanding.Gate
	if cfg.CustomerStandingEnforced {
		standingClient, standingErr := customerstanding.NewClient(customerstanding.Config{
			BaseURL: cfg.CustomerServiceURL, ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret,
		})
		if standingErr != nil {
			logging.Fatal("configuration", "HAULING_CUSTOMER_STANDING_ENFORCED: %v", standingErr)
		}
		customerStandingGate = customerstanding.NewGate(standingClient)
	}
	bookingService := bookingusecases.NewBookingService(bookingusecases.Options{
		Bookings:     bookingRepo,
		Availability: availabilityStore,
		Trucks:       truckLookup{trucks: truckRepo},
		Capability:   capability.authority,
		CapabilityMatching: bookingusecases.CapabilityMatchingConfig{
			Enabled:    cfg.CapabilityMatchingEnabled,
			FailClosed: cfg.FailClosedTruckLookup,
		},
		Payments:           paymentClient,
		CommerceSettlement: commerceSettlement,
		// Section 10 corporate completion. Both default off; see each flag's
		// own doc comment in internal/config for what turning it on changes.
		ManagedSettlement:    bookingusecases.ManagedSettlementConfig{Enabled: cfg.HaulingManagedSettlementEnabled},
		ManagedHandoff:       managedHandoff,
		CompletedWorkEnabled: cfg.HaulingFleetCompletedWorkEnabled,
		Notifier:             bookingNotifier,
		MatchTimeoutSeconds:  cfg.BookingMatchTimeout,
		SearchWindowSeconds:  cfg.BookingSearchWindow,
		MaxRadiusKm:          cfg.MatchMaxRadiusKm,
		HandoverSecret:       cfg.HandoverSecret,
		AllowCashPayments:    cfg.CashPaymentsEnabled,
		Restrictions:         restrictionService,
		Suitability:          admincommands.SuitabilityGate{DB: db},
		// nil when HAULING_ROUTES_API_KEY is unset: routes are then never
		// fetched and the apps fall back to straight-line geometry.
		Routes:           routesClient,
		CustomerStanding: customerStandingGate,
	})
	// Customer tracking reuses the Share Journey booking-bound reader: only the
	// current assignment's point, never the driver's global heartbeat.
	bookingService.WithBookingLocation(shareService)
	// Pickup and drop-off ETAs: road routes when HAULING_ROUTES_API_KEY is
	// set, otherwise a straight-line estimate at truck speeds.
	bookingService.WithETAEstimator(&journeyshare.RouteEstimator{
		Client: routesClient, Mode: routing.TravelModeDrive,
		Fallback: journeyshare.StraightLineEstimator{SpeedKmh: 20, RoadFactor: 1.35},
	})
	if cfg.WaitingEnabled {
		defaults := bookingmodels.WaitingPolicy{
			FreeMinutes: cfg.WaitingFreeMinutes, BlockMinutes: cfg.WaitingBlockMinutes, BlockFeeKobo: cfg.WaitingBlockFeeKobo,
		}
		if err := defaults.Validate(); err != nil {
			logging.Fatal("configuration", "HAULING_WAITING_* rates are invalid: %v", err)
		}
		bookingService.WithWaiting(bookingrepo.NewWaitingRepository(db), defaults)
	}
	// Drivers' fuel price reports go to pricing whenever it is reachable,
	// whether or not shadow pricing is on.
	var fuelReporter fuelrelay.Reporter
	if fuelClient := pricingclient.New(pricingclient.Options{
		BaseURL: cfg.PricingURL, ServiceName: "driver-hauling-service", Secret: cfg.PricingSecret,
	}); fuelClient.Configured() {
		fuelReporter = fuelClient
	}
	if cfg.PricingShadowEnabled {
		central := pricingclient.New(pricingclient.Options{
			BaseURL: cfg.PricingURL, ServiceName: "driver-hauling-service", Secret: cfg.PricingSecret,
		})
		if central.Configured() {
			bookingService.WithPricingShadow(central)
			logging.Success("pricing", "shadow pricing on: every new booking is also priced by pricing-service for comparison")
		} else {
			logging.Notice("pricing", "HAULING_PRICING_SHADOW_ENABLED is set but HAULING_PRICING_URL or HAULING_PRICING_SECRET is empty: shadow pricing is off")
		}
	}
	authorityHandler := fleetauthority.New(db, fleetauthority.Flags{
		Enabled: cfg.FleetIntegrationEnabled, KillSwitch: cfg.FleetIntegrationKillSwitch,
	})
	inboundVerifier := serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute)
	// uploadService forwards driver documents and photos to media-file-service
	// under this service's credentials; nil when media is not configured.
	var uploadService *provideruploadsusecases.UploadService
	var custodyMedia *mediaclient.Client
	if strings.TrimSpace(cfg.MediaURL) != "" && strings.TrimSpace(cfg.MediaToken) != "" {
		custodyMedia = mediaclient.New(mediaclient.Config{BaseURL: cfg.MediaURL, ServiceName: "driver-hauling-service", Token: cfg.MediaToken, HTTPClient: &http.Client{Timeout: 10 * time.Second}})
		uploadService = provideruploadsusecases.NewUploadService(custodyMedia)
	}
	privateExecutionService := privateexecution.NewService(
		privateexecution.NewRepository(db),
		privateexecution.NewHTTPAcceptanceVerifier(cfg.FleetServiceURL, cfg.FleetServiceCaller,
			cfg.FleetServiceSecret, cfg.FleetServiceTimeout),
		cfg.PrivateExecutionEnabled, cfg.FleetIntegrationKillSwitch).WithRestrictionGate(restrictionService)
	providerAssignmentClient := providerassignments.NewClient(cfg.FleetServiceURL,
		cfg.FleetServiceCaller, cfg.FleetServiceSecret, cfg.FleetServiceTimeout)
	// HLG-018: canonical completed-work delivery rides the SAME outbox table
	// as the Fleet domain events above, with its own target and its own
	// outcome classification. It is gated separately because a deployment can
	// legitimately emit domain events without yet being certified to report
	// completed work.
	if cfg.HaulingFleetCompletedWorkEnabled && fleetCompat != nil && !cfg.FleetIntegrationKillSwitch {
		go (&completedwork.Worker{DB: db, Client: fleetCompat, Enabled: true}).Run(ctx, 5*time.Second)
		logging.Notice("hauling-fleet", "canonical completed-work delivery enabled")
	}
	// Section 13: analytics-addressed rows (recovery, guarantee and capability
	// facts) had no worker at all before this.
	if cfg.AnalyticsEventsEnabled && cfg.AnalyticsURL != "" && len(cfg.AnalyticsSecret) > 0 {
		go (&networkevents.Worker{DB: db, Deliverer: sharedevents.HTTPDeliverer{
			BaseURL: cfg.AnalyticsURL, Path: networkanalytics.IngestPath,
			ServiceName: "driver-hauling-service", Secret: cfg.AnalyticsSecret,
		}}).Run(ctx, 10*time.Second)
		// Supply and demand, observed from the matcher's own online set once
		// per bucket.
		go (&networkobserver.Observer{DB: db, Online: availabilityStore}).Run(ctx)
		logging.Notice("hauling-analytics", "network analytics delivery enabled")
	}
	// Admin Section 6: owner-signed coverage manifests + supply roster. Off
	// unless HAULING_ANALYTICS_PRODUCER_ENABLED (and _ROSTER_ENABLED) is true.
	if coverageProducer, err := analyticsproducer.Runtime(ctx, db, availabilityStore); err != nil {
		logging.Fatal("configuration", "Hauling analytics coverage producer configuration invalid")
	} else if coverageProducer != nil {
		go coverageProducer.Run(ctx, func(step string, err error) { logging.Error("hauling-analytics-coverage", "%s: %v", step, err) })
	}
	if cfg.OutboxWorkerEnabled && cfg.FleetIntegrationEnabled && !cfg.FleetIntegrationKillSwitch {
		go (&fleetauthority.OutboxWorker{DB: db, URL: cfg.FleetEventURL, Secret: cfg.FleetEventSecret}).Run(ctx)
	}

	// notificationClient brokers provider-app notification access to
	// notification-service (feed, realtime token, device registration). Empty
	// BaseURL skips the proxy routes (local dev without notification-service).
	notificationClient := notifications.Client{
		BaseURL:     cfg.NotificationURL,
		ServiceName: "driver-hauling-service",
		Secret:      cfg.NotificationSecret,
	}

	// Auto-complete worker: promotes delivered bookings to completed after the
	// grace period. Runs until ctx is cancelled (i.e. service shutdown).
	if !cfg.FleetIntegrationKillSwitch {
		go bookingService.RunAutoCompleteWorker(ctx)
	}

	// Match recovery worker: re-adopts bookings whose in-memory matcher was lost
	// (e.g. across a restart) so they resume matching or go unmatched instead of
	// stranding in pending_match forever.
	if !cfg.FleetIntegrationKillSwitch {
		go bookingService.RunMatchRecoveryWorker(ctx)
	}

	// Section 17: drives each recovery replacement's durable payment rebind
	// obligation through Wallet whenever recovery runs with Wallet configured
	// (HAULING_RECOVERY_PAYMENT_REBIND_WORKER_ENABLED=false switches it off).
	// The settlement-time guard remains the backstop either way.
	if cfg.RecoveryPaymentRebindWorkerEnabled && cfg.RecoveryEnabled && capability.paymentRebinds != nil {
		go capability.paymentRebinds.Run(ctx, 15*time.Second)
		logging.Notice("hauling-recovery", "payment rebind obligation worker enabled")
	}

	// Outbox and reconciliation health, in the same metric names every other
	// service reports (OBS-006, OBS-007). Hauling's completed-work outbox
	// carries the corporate money path to Fleet; before this, a row stuck in
	// RECONCILIATION_REQUIRED was only visible to someone running psql.
	//
	// The source description lives with the table's writer, where a test can
	// run it against the real migrated schema.
	haulingMetrics := outboxmetrics.NewReporter(db, completedwork.MetricsInterval,
		completedwork.MetricsSource()).WithAuthToken(cfg.MetricsAuthToken)

	// ─── HTTP ──────────────────────────────────────────────────────────────────
	// Customer movement events. The sweeper reads committed booking state and
	// queues what changed; the publisher delivers it to the customer context
	// owner. Both are additive: neither can fail a haulage.
	if cfg.CustomerMovementEventsEnabled {
		go (&events.MovementReconciler{Pool: db, BaseURL: cfg.CustomerServiceURL, ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret, Metrics: haulingobservability.Metrics}).Run(ctx)
		go movement.NewPublisher(db).Run(ctx, 10*time.Second)
		go (&events.MovementPublisher{
			Pool:  db,
			Owner: movement.SourceService,
			Deliverer: &events.HTTPDeliverer{
				BaseURL: cfg.CustomerServiceURL, Path: events.CustomerMovementIngressPath,
				ServiceName: movement.SourceService, Secret: cfg.CustomerServiceSecret,
			},
		}).Run(ctx, 5*time.Second)
	}

	ownerAdmin, err := adminresources.Runtime(ctx, db)
	if err != nil {
		logging.Fatal("configuration", "Hauling owner admin configuration invalid")
	}
	// Admin Section 10 owner command boundary. Both switches default off
	// (HAULING_ADMIN_COMMAND_WRITES_ENABLED / _READBACK_ENABLED); with both off
	// no key, policy or schema is touched.
	commandSpec, _ := admincommand.ForOwner(adminresources.Owner)
	ownerCommands, err := admincommand.Runtime(ownerAdmin, commandSpec, admincommands.New(capability.service, capability.recoveryService), "HAULING")
	if err != nil {
		logging.Fatal("configuration", "Hauling owner admin command configuration invalid")
	}
	// HQ-approved booking cancellations (CANCEL_BOOKING) run through the
	// booking feature's own CancelBooking path once their decision commits.
	adminCancelWorker := &admincancel.Worker{DB: db, Cancel: bookingService.AdminCanceller(), Name: "hauling"}
	go adminCancelWorker.Run(ctx, 5*time.Second)
	opts := serviceapp.Options{
		RegisterRoot: func(root *gin.Engine) {
			if cfg.VerificationIntakeEnabled {
				(&verificationintake.Receiver{DB: db, Verifier: serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					Source: hqverification.Source, Applier: hqverification.Applier{}}).Register(root)
			}
			ownerAdmin.Register(root)
			ownerCommands.Register(root)
			customershare.Register(root, shareService, fleetauthority.BoundaryWithDB(db, inboundVerifier, []string{"customer-service"}), fleetauthority.BoundaryWithDB(db, inboundVerifier, []string{"vendor-service"}))
			if cfg.FleetEventsConsumerEnabled {
				registerFleetEventConsumer(root, serviceauth.ParseSecrets(cfg.ServiceSecrets)["fleet-partner-service"], db, restrictionService)
			}
		},
		Name:        "hauling-service",
		DefaultAddr: cfg.HTTPAddr,
		APIBase:     "/api/v1/hauling",
		Capabilities: []string{
			"truck provider auth (OTP phone)",
			"truck provider profiles and truck records",
			"provider availability management (online/offline via Redis)",
			"customer availability check",
			"haulage bookings with async provider matching",
			"booking lifecycle: accept -> pickup -> deliver -> complete",
			"fare estimation",
		},
		ReadyChecks: []func(context.Context) error{
			db.Ping,
			func(ctx context.Context) error {
				return redisClient.Ping(ctx).Err()
			},
		},
		Workers: []func(context.Context) error{
			func(ctx context.Context) error {
				// C6: truck providers and trucks go to the HQ verification inbox.
				if !cfg.HQVerificationActive() {
					if cfg.VerificationIntakeEnabled {
						log.Printf("HAULING_VERIFICATION_INTAKE_ENABLED is set but HAULING_VERIFICATION_INTAKE_URL/SECRET are missing; HQ verification intake is inactive")
					}
					return nil
				}
				return verificationintake.Run(ctx, hqverification.NewSweeper(db), &verificationintake.Worker{DB: db, Notices: verificationintake.NewNoticeClient(cfg.NotificationURL, verificationintake.SourceHauling, cfg.NotificationSecret), Owner: "hauling-verification-intake",
					Client: &verificationintake.Client{BaseURL: cfg.VerificationIntakeURL, Caller: verificationintake.SourceHauling, Secret: []byte(cfg.VerificationIntakeSecret)}}, 15*time.Second)
			},
			haulingMetrics.Run,
			func(ctx context.Context) error {
				capability.service.RunMaintenanceWorker(ctx,
					cfg.CapabilityMaintenanceInterval, cfg.MatchDecisionRetention)
				return nil
			},
			func(ctx context.Context) error {
				capability.runPolicyReconciler(ctx)
				return nil
			},
		},
		Register: func(group *gin.RouterGroup) {
			haulingMetrics.RegisterRoutes(group)
			// Customer V4 §27.2: the capability, matching, recovery and
			// reconciliation registry was recorded but never exported. Private,
			// HMAC-verified scrape, the same shape as Taxi's.
			group.GET("/internal/metrics", serviceauth.Middleware(inboundVerifier), func(c *gin.Context) {
				switch c.GetString("service_name") {
				case "admin-backoffice-service", "analytics-service":
				default:
					c.AbortWithStatus(http.StatusForbidden)
					return
				}
				c.String(http.StatusOK, haulingobservability.Render()+haulingMetrics.Render()+journeyshare.Render())
			})
			// HLG-021: the server-side typed financial projection. Mounted on
			// the ROOT group so every provider-facing response is covered,
			// including any route added later; it no-ops for customer and
			// internal requests, and for an independent driver it never
			// touches the body at all.
			group.Use(apiresponse.ProviderFinancialPrivacy(
				fleetCorporateContext, cfg.HaulingTypedFinancialVisibilityEnabled,
				providerauthusecases.ProviderRole, providerauthusecases.ProviderService))
			group.Use(func(c *gin.Context) {
				if cfg.FleetIntegrationKillSwitch && c.Request.Method != http.MethodGet && c.Request.Method != http.MethodHead && c.Request.Method != http.MethodOptions {
					c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"success": false, "error": gin.H{"code": "integration_kill_switch", "message": "Hauling writes are temporarily disabled."}})
					return
				}
				if cfg.CommerceIntegrationKillSwitch && strings.Contains(c.Request.URL.Path, "/internal/commerce/") &&
					c.Request.Method != http.MethodGet && c.Request.Method != http.MethodHead && c.Request.Method != http.MethodOptions {
					c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"success": false, "error": gin.H{"code": "commerce_integration_kill_switch", "message": "Hauling commerce writes are temporarily disabled."}})
					return
				}
				c.Next()
			})
			providerauthhttp.RegisterProviderAuthRoutes(group, authService)
			providerprofilehttp.RegisterProfileRoutes(group, profileService, authService)
			provideruploadshttp.RegisterUploadRoutes(group, uploadService, authService)
			capability.registerRoutes(group, authService, cfg.ServiceSecrets)
			availabilityhttp.RegisterAvailabilityRoutes(group, availService, authService, customerSigner)
			bookinghttp.RegisterBookingRoutes(group, bookingService, authService, customerSigner, cfg.TrackTokenSecret, providerRepo, truckRepo, redisClient)
			group.Group("/provider", sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)).
				POST(fuelrelay.Path, fuelrelay.Handler(fuelReporter, providerSubject))
			notificationhttp.RegisterNotificationRoutes(group, notificationClient, authService.AccessSigner(), customerSigner)
			if cfg.ChatActive() {
				// The truck driver's chats and calls with customers and fleets.
				driverchat.Register(
					group.Group("/provider/chat", sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)),
					&driverchat.Service{
						Client: commcontract.Client{BaseURL: cfg.CommunicationURL, ServiceName: "driver-hauling-service", Secret: cfg.CommunicationSecret,
							HTTPClient: &http.Client{Timeout: 15 * time.Second}},
						ActorType: commcontract.ActorTruck,
						Admit:     haulchat.Admit(providerRepo, sessionRepo),
					},
					haulchat.Who)
			}
			identityhttp.RegisterIdentityRoutes(group, authService, serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute))
			if cfg.WaitingEnabled {
				bookinghttp.RegisterWaitingAdminRoutes(group, bookingService, serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute))
			}
			// C6: with HQ verification active, HQ decides truck providers; the
			// local approval route stays off unless explicitly kept on.
			if cfg.ProviderLocalApprovalEnabled {
				providerapprovalhttp.RegisterRoutes(group, providerapprovalusecases.NewService(providerapprovalrepositories.NewPostgresRepository(db).WithPlatformEvents(platformEvents)), serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute))
			}
			if len(serviceauth.ParseSecrets(cfg.ServiceSecrets)) > 0 {
				custodyops.RegisterInternal(group, custodyops.NewRepository(db, "HAULING"), inboundVerifier,
					custodyops.MediaFileAuthorizer{Client: custodyMedia, AllowedOwners: map[string]struct{}{"driver-hauling-service": {}, "vendor-service": {}}},
					custodyops.Policy{}, []string{"vendor-service", "operations-service"})
			}
			custodyops.RegisterProvider(group, custodyops.NewRepository(db, "HAULING"), authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService)

			// The internal commerce delivery-quote contract (Vendor Service
			// Section 17C). It answers serviceability and price for a route;
			// it creates no booking and matches no provider.
			//
			// Registration is skipped entirely when this deployment holds no
			// secret for the vendor caller, so a deployment that does not
			// serve commerce quotes exposes no route to probe rather than one
			// that answers 401 and confirms it exists.
			if _, trusted := serviceauth.ParseSecrets(cfg.ServiceSecrets)[commercequote.SignatureCaller]; trusted && cfg.CommerceIntegrationEnabled {
				haulingcommercequote.Register(
					group,
					haulingcommercequote.NewHandler(haulingcommercequote.New(
						haulingcommercequote.Options{
							Store:        haulingcommercequote.NewRepository(db),
							Availability: availabilityStore,
							Trucks:       commerceTruckLookup{trucks: truckRepo},
							MaxRadiusKm:  cfg.MatchMaxRadiusKm,
							TTL:          cfg.CommerceQuoteTTL,
						},
					)),
					db,
					serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					[]string{commercequote.SignatureCaller},
				)
			}

			// The internal commerce mission contract (Vendor Service Section
			// 17F). Unlike the quote surface above this one EXECUTES: it
			// creates a real booking and starts provider matching for a fee
			// the customer has already paid. It is skipped without a booking
			// service rather than accepting hauls nothing would ever match.
			if _, trusted := serviceauth.ParseSecrets(cfg.ServiceSecrets)[commercemission.SignatureCaller]; trusted && cfg.CommerceIntegrationEnabled &&
				bookingService != nil {
				bookinghttp.RegisterCommerceHandover(group, bookingService, db,
					serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					[]string{commercemission.SignatureCaller})
				haulingcommercemission.Register(
					group,
					haulingcommercemission.NewHandler(haulingcommercemission.New(
						haulingcommercemission.Options{
							Store:   haulingcommercemission.NewRepository(db).WithCustody(custodyops.NewRepository(db, "HAULING")),
							Matcher: bookingService,
						},
					)),
					db,
					serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					[]string{commercemission.SignatureCaller},
				)
				// The shared cross-authority capability contract Vendor reads
				// to decide whether Hauling may be selected at all. Mounted
				// beside the mission routes and behind the same boundary.
				haulingcommercemission.RegisterCapability(
					group,
					haulingcommercemission.CapabilityProvider{Options: haulingcommercemission.CapabilityOptions{
						Enabled:                    true,
						CorporateProviderSupported: cfg.HaulingFleetProviderWorkEnabled,
					}},
					db,
					serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					[]string{commercemission.SignatureCaller},
				)
				// The read-only planning surface Vendor's just-in-time
				// orchestration reads before it commits. It creates nothing:
				// no mission, no booking, no offer, no reservation, and it
				// names no provider or truck.
				haulingcommercemission.RegisterSupplyPreview(
					group,
					capability.previewer,
					db,
					serviceauth.NewVerifier(serviceauth.ParseSecrets(cfg.ServiceSecrets), 5*time.Minute),
					[]string{commercemission.SignatureCaller},
					cfg.SupplyPreviewEnabled,
				)
			}
			fleetauthority.Register(group, authorityHandler, inboundVerifier, splitCSV(cfg.FleetAllowedCallers))
			// FLEET-10.2: the provider accepts or declines an organization
			// association with their own session; Fleet reads it back.
			fleetauthority.RegisterProviderConsent(group.Group("/provider/organization-associations"), authorityHandler,
				sharedauth.BearerMiddleware(authService.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService))
			restrictions.Register(group, restrictionService, authorityHandler, inboundVerifier, splitCSV(cfg.FleetAllowedCallers))
			privateexecution.Register(group, privateexecution.NewHandler(privateExecutionService),
				authorityHandler, inboundVerifier, splitCSV(cfg.FleetAllowedCallers))
			providerassignments.Register(group, authService, providerAssignmentClient)
			// Section 10: the canonical provider-facing corporate surface
			// (company-assignment LIST/detail/accept/decline and organization
			// offer LIST/detail/accept/decline), shared with Taxi. The LIST
			// reads are what make reconnect recovery work: a restarted
			// provider app reads its corporate work back rather than hoping a
			// notification arrived.
			providerassignments.RegisterFleetWork(group, authService,
				fleetProviderWorkClient, fleetCorporateContext,
				cfg.HaulingFleetProviderWorkEnabled)
			completedwork.RegisterRoutes(group,
				completedwork.NewHandler(&completedwork.Store{DB: db}, splitCSV(cfg.FleetAllowedCallers)),
				inboundVerifier)
		},
	}
	engine := serviceapp.NewRouter(opts)
	return &modhost.Module{
		Name:    "hauling",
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

func splitCSV(value string) []string {
	var out []string
	for _, item := range strings.Split(value, ",") {
		if item = strings.TrimSpace(item); item != "" {
			out = append(out, item)
		}
	}
	return out
}

// truckLookup adapts the provider_profile truck repository to the booking
// usecase TruckLookup interface, so the matcher can filter providers by truck
// type and capacity without the usecase importing the provider_profile package.
type truckLookup struct {
	trucks providerprofilerepositories.TruckRepository
}

func (t truckLookup) GetTruck(ctx context.Context, truckID string) (bookingusecases.TruckInfo, error) {
	truck, err := t.trucks.GetByIDAnywhere(ctx, truckID)
	if err != nil {
		return bookingusecases.TruckInfo{}, err
	}
	return bookingusecases.TruckInfo{
		TruckType:  truck.TruckType,
		CapacityKg: truck.CapacityKg,
		Status:     truck.Status,
	}, nil
}

// commerceTruckLookup adapts the same truck repository to the commerce quote
// service's own narrow lookup, so a quote applies exactly the truck-capacity
// and truck-type filters the matcher will later apply. A quote issued on
// looser rules than the matcher enforces is a quote that cannot be filled.
type commerceTruckLookup struct {
	trucks providerprofilerepositories.TruckRepository
}

func (t commerceTruckLookup) GetTruck(ctx context.Context, truckID string) (haulingcommercequote.TruckInfo, error) {
	truck, err := t.trucks.GetByIDAnywhere(ctx, truckID)
	if err != nil {
		return haulingcommercequote.TruckInfo{}, err
	}
	return haulingcommercequote.TruckInfo{
		TruckType:  truck.TruckType,
		CapacityKg: truck.CapacityKg,
		Status:     truck.Status,
	}, nil
}

func logConnectivity(ctx context.Context, databaseURL, redisAddr string, db interface{ Ping(context.Context) error }, redisClient interface {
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
// matcher, availability and private-execution gates already consult.
func registerFleetEventConsumer(root *gin.Engine, fleetSecret []byte, db fleetevents.Querier, restrictionService *restrictions.Service) {
	inbox, err := fleetevents.NewInbox(db, "hauling_fleet_event_inbox")
	if err != nil {
		logging.Fatal("fleet events", "%v", err)
	}
	handler, err := fleetevents.NewHandler("driver-hauling-service", inbox,
		fleetevents.RestrictionProcessor("HAULING", restrictionService.FleetEventApplier()))
	if err != nil {
		logging.Fatal("fleet events", "%v", err)
	}
	fleetevents.Register(root, serviceauth.Secrets{fleetevents.Producer: fleetSecret}, handler)
}

// startFleetPlatformEvents returns the platform-event producer and runs its
// relay when HAULING_FLEET_PLATFORM_EVENTS_ENABLED is on; otherwise nil (no
// events are recorded).
func startFleetPlatformEvents(ctx context.Context, cfg config.Config, db *pgxpool.Pool) *fleetevents.PlatformOutbox {
	if !cfg.FleetPlatformEventsEnabled {
		logging.Notice("fleet-platform-events", "off (HAULING_FLEET_PLATFORM_EVENTS_ENABLED=false)")
		return nil
	}
	producer, err := fleetevents.NewPlatformOutbox(cfg.FleetServiceCaller, "hauling_fleet_platform_outbox", "hauling_fleet_platform_event_versions")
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
	logging.Success("fleet-platform-events", "relaying provider availability/verification to %s", cfg.FleetServiceURL)
	return producer
}
