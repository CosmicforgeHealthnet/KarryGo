package main

import (
	"context"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/joho/godotenv"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	"cosmicforge/logistics/services/communication-service/internal/config"
	"cosmicforge/logistics/services/communication-service/internal/database"
	"cosmicforge/logistics/services/communication-service/internal/events"
	threadhttp "cosmicforge/logistics/services/communication-service/internal/features/threads/http"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
	threadusecases "cosmicforge/logistics/services/communication-service/internal/features/threads/usecases"
	"cosmicforge/logistics/services/communication-service/internal/jobs"
	"cosmicforge/logistics/shared/go/logging"
	"cosmicforge/logistics/shared/go/serviceapp"
	"cosmicforge/logistics/shared/go/serviceauth"
)

func main() {
	_ = godotenv.Load()

	cfg := config.Load()
	if err := cfg.Validate(); err != nil {
		logging.Fatal("configuration", "%v", err)
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	db, err := database.NewPool(ctx, cfg.DatabaseURL)
	if err != nil {
		logging.Fatal("database", "create pool: %v", err)
	}
	defer db.Close()
	if err := db.Ping(ctx); err != nil {
		logging.Error("database", "ping failed (service will report not-ready): %v", err)
	} else {
		logging.Success("database", "connected")
	}

	if cfg.Migration {
		migrationCtx, migrationCancel := context.WithTimeout(ctx, 60*time.Second)
		if err := database.ApplyMigrations(migrationCtx, db, "migrations"); err != nil {
			migrationCancel()
			logging.Fatal("migration", "apply communication-service migrations: %v", err)
		}
		migrationCancel()
		logging.Success("migration", "applied successfully")
	}

	if len(cfg.ServiceSecrets) == 0 {
		logging.Notice("events", "COMMUNICATION_SERVICE_SECRETS is empty: no service can reach communication-service yet")
	}

	cf, err := cfmeet.New(cfg.CFMeetBaseURL, cfg.CFMeetCredential, 15*time.Second)
	if err != nil {
		// The error never contains the credential.
		logging.Fatal("cfmeet", "%v", err)
	}

	owners := threadusecases.DefaultActorOwners()
	service := threadusecases.NewService(threadusecases.Options{
		DB: db,
		Tx: func(ctx context.Context, fn func(q database.Querier) error) error {
			return database.WithinTx(ctx, db, func(tx pgx.Tx) error { return fn(tx) })
		},
		Store:  threadrepositories.NewStore(),
		Inbox:  events.NewInbox(db),
		CFMeet: cf,
		Retention: threadmodels.Retention{
			View: time.Duration(cfg.ViewDays) * 24 * time.Hour,
			Keep: time.Duration(cfg.KeepDays) * 24 * time.Hour,
		},
		SessionTTL:  cfg.SessionTTL,
		ActorOwners: owners,
		Support:     threadrepositories.NewStore(),
		Reader:      cf,
	})

	onWorkerError := func(name string, err error) { logging.Error("worker", "%s: %v", name, err) }
	workers := []func(context.Context) error{
		func(runCtx context.Context) error {
			jobs.Job{Name: "nonce-prune", Interval: 10 * time.Minute, Pass: func(passCtx context.Context) error {
				return events.PruneNonces(passCtx, db)
			}}.Run(runCtx, onWorkerError)
			return nil
		},
		func(runCtx context.Context) error {
			// Makes CF Meet match every changed thread: new chats, members,
			// closes and ended calls.
			jobs.Job{Name: "cfmeet-sync", Interval: cfg.SyncInterval, Pass: func(passCtx context.Context) error {
				_, err := service.SyncPass(passCtx, cfg.BatchSize)
				return err
			}}.Run(runCtx, onWorkerError)
			return nil
		},
		func(runCtx context.Context) error {
			// Ends support joins whose time ran out; the sync then takes the
			// agents out of CF Meet within seconds.
			jobs.Job{Name: "support-expiry", Interval: time.Minute, Pass: func(passCtx context.Context) error {
				_, err := service.SupportExpiryPass(passCtx, cfg.BatchSize)
				return err
			}}.Run(runCtx, onWorkerError)
			return nil
		},
		func(runCtx context.Context) error {
			// Hides finished chats after the viewing window and deletes them
			// after the keep period, except under legal hold.
			jobs.Job{Name: "retention", Interval: cfg.RetentionInterval, Pass: func(passCtx context.Context) error {
				if _, err := service.RetentionPass(passCtx, cfg.BatchSize); err != nil {
					return err
				}
				_, err := service.PurgePass(passCtx, cfg.BatchSize)
				return err
			}}.Run(runCtx, onWorkerError)
			return nil
		},
	}

	serviceapp.Run(serviceapp.Options{
		Name:        "communication-service",
		DefaultAddr: cfg.HTTPAddr,
		APIBase:     "/api/v1/communication",
		Capabilities: []string{
			"in-app chat and voice calls on CF Meet",
			"order, delivery and trip conversations",
			"participant replacement and conversation close",
			"30-day viewing and 90-day retention",
		},
		ReadyChecks: []func(context.Context) error{db.Ping},
		RegisterRoot: func(router *gin.Engine) {
			threadhttp.Register(router, threadhttp.Options{
				Service:     service,
				Verifier:    serviceauth.NewVerifier(cfg.ServiceSecrets, 5*time.Minute),
				NonceStore:  db,
				ActorOwners: owners,
			})
		},
		Workers: workers,
	})
}
