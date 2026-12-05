package app

import (
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/shared/go/commcontract"
)

// ChatEventRoute keeps chat events (fleetchat) away from the general stream
// worker: they belong to communication-service only.
func ChatEventRoute() events.Route { return events.Route{Except: commcontract.EventTypes()} }

// ChatOutboxWorker delivers fleet chat events to communication-service. It is
// nil until the communication-service client is configured; the events then
// wait, durably, in the outbox.
func ChatOutboxWorker(cfg config.Config, pool *pgxpool.Pool, metrics *observability.Metrics) (*events.OutboxWorker, error) {
	client := cfg.Clients["communication-service"]
	if !client.Configured() {
		return nil, nil
	}
	publisher, err := events.NewHTTPPublisher(client.BaseURL, "/internal/communication/v1/events", config.ServiceName, client.Secret, cfg.HTTPClientTimeout)
	if err != nil {
		return nil, err
	}
	return &events.OutboxWorker{
		Repository: events.NewOutboxRepository(pool), Publisher: publisher, Metrics: metrics,
		Owner: ids.New("chat"), PollInterval: cfg.OutboxPollInterval, Lease: cfg.JobLeaseDuration,
		Environment: cfg.AppEnv, Route: events.Route{Only: commcontract.EventTypes()},
	}, nil
}
