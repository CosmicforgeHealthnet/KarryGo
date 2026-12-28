// Package app builds the driver account module: one sign-in for a driver who
// works in several modes, and the links from that driver to each mode
// account.
//
// It registers itself with the process's driverlink registry, which is what
// lets the host accept a driver token on any mode's routes.
package app

import (
	"context"
	"log"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/driver/internal/config"
	"cosmicforge/logistics/services/driver-service/driver/internal/database"
	identityclients "cosmicforge/logistics/services/driver-service/driver/internal/features/identity/clients"
	identityhttp "cosmicforge/logistics/services/driver-service/driver/internal/features/identity/http"
	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/repositories"
	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/usecases"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/services/driver-service/internal/modhost"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/notifications"
	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/phonenumber"
	"cosmicforge/logistics/shared/go/serviceapp"
)

// OutboxTable holds identity.driver.linked.v1 until it is relayed.
const OutboxTable = "driver_outbox"

// Build builds the driver account module. Startup failures stop the process.
func Build(ctx context.Context) *modhost.Module {
	cfg := config.Load()
	if err := cfg.Validate(); err != nil {
		log.Fatalf("driver: %v", err)
	}
	registry := driverlink.FromContext(ctx)
	if registry == nil {
		log.Fatalf("driver: no driver-account registry in the start-up context")
	}

	db, err := database.NewPool(ctx, cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("driver: database: %v", err)
	}
	if cfg.Migration {
		if err := ensureSchema(ctx, db, cfg.DatabaseURL); err != nil {
			log.Fatalf("driver: %v", err)
		}
		if err := database.ApplyMigrations(ctx, db, cfg.MigrationsDir); err != nil {
			log.Fatalf("driver: migrations: %v", err)
		}
	}

	store, err := outbox.NewStore(db, OutboxTable)
	if err != nil {
		log.Fatalf("driver: outbox: %v", err)
	}
	testLogin, err := sharedauth.ParseTestLogin(cfg.AppEnv, cfg.TestLoginPhones, cfg.TestLoginCode, phonenumber.NormalizeNigerianPhoneNumber)
	if err != nil {
		log.Fatalf("driver: test sign-in: %v", err)
	}
	var sender usecases.OTPSender
	if cfg.NotificationURL != "" {
		sender = identityclients.NewEmailOTPSender(notifications.Client{
			BaseURL:     cfg.NotificationURL,
			HTTPClient:  &http.Client{Timeout: 10 * time.Second},
			ServiceName: usecases.Producer,
			Secret:      cfg.NotificationSecret,
		})
	} else {
		log.Printf("driver: DRIVER_NOTIFICATION_URL is not set; email sign-in codes are not sent")
	}

	service := usecases.NewService(usecases.Options{
		Repo:               repositories.NewPostgres(db),
		Outbox:             store,
		Registry:           registry,
		AccessTokenSecret:  cfg.AccessTokenSecret,
		RefreshTokenSecret: cfg.RefreshTokenSecret,
		OTPSecret:          cfg.OTPSecret,
		AccessTokenTTL:     cfg.AccessTokenTTL,
		RefreshTokenTTL:    cfg.RefreshTokenTTL,
		OTPTTL:             cfg.OTPTTL,
		OTPMaxAttempts:     cfg.OTPMaxAttempts,
		OTPRateWindow:      cfg.OTPRateWindow,
		OTPMaxRequests:     cfg.OTPMaxRequests,
		OTPDebug:           cfg.OTPDebug,
		TestLogin:          testLogin,
		OTPSender:          sender,
		Logger:             log.Default(),
	})
	registry.RegisterIdentity(service)

	var workers []func(context.Context) error
	if cfg.EventsURL != "" {
		publisher, err := outbox.NewHTTPPublisher(cfg.EventsURL, cfg.EventsPath, usecases.Producer, cfg.EventsSecret, 10*time.Second)
		if err != nil {
			log.Fatalf("driver: events relay: %v", err)
		}
		relay := outbox.NewWorker(store, publisher, outbox.WorkerConfig{
			Owner:   "driver-link-relay",
			OnError: func(err error) { log.Printf("driver: link relay: %v", err) },
		})
		workers = append(workers, relay.Run)
	}

	if cfg.LinkBackfill {
		// Runs once the host has built every mode, so all of them are
		// registered by the time it lists accounts.
		workers = append(workers, func(ctx context.Context) error {
			reports, err := service.Backfill(ctx)
			for _, r := range reports {
				log.Printf("driver link backfill: %s", r)
			}
			return err
		})
	}

	handler := identityhttp.NewHandler(service, cfg.OTPDebug)
	opts := serviceapp.Options{
		Name:    "driver-service",
		APIBase: "/api/v1/driver",
		Capabilities: []string{
			"one driver sign-in across taxi, bike delivery and haulage",
			"links between a driver and their mode accounts",
			"joining another mode",
		},
		ReadyChecks: []func(context.Context) error{db.Ping},
		Workers:     workers,
		Register:    handler.Register,
	}
	engine := serviceapp.NewRouter(opts)
	return &modhost.Module{
		Name:    "driver",
		Handler: engine,
		Routes:  modhost.GinRoutes(engine),
		Workers: workers,
		Close:   db.Close,
	}
}

// ensureSchema creates the schema the database URL puts first on the
// search_path, so the migration tracker and tables land there and not in
// public.
func ensureSchema(ctx context.Context, db *pgxpool.Pool, databaseURL string) error {
	parsed, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		return err
	}
	schema := modhost.FirstSchema(parsed.ConnConfig.RuntimeParams)
	if schema == "public" {
		return nil
	}
	_, err = db.Exec(ctx, "CREATE SCHEMA IF NOT EXISTS "+pgx.Identifier{schema}.Sanitize())
	return err
}
