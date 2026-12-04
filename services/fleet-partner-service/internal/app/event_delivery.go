package app

import (
	"context"
	"net/http"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/redis/go-redis/v9"

	"cosmicforge/logistics/shared/go/logging"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/realtime"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// AnalyticsConsumerName is the consumer name of the curated analytics feed.
const AnalyticsConsumerName = "analytics-service"

// AnalyticsCuratedPatterns is the curated Section 61 event set forwarded to
// analytics-service (60.3): operational outcomes analytics read models need,
// never personal or audit-classified detail.
var AnalyticsCuratedPatterns = []string{
	"organization.status_changed",
	"transport_order.*",
	"shipment.*",
	"assignment.*",
	"trip_projection.*",
	"invoice.*",
	"fuel_transaction.*",
	"asset_defect.*",
	"work_order.*",
	"inspection.*",
	"route_plan.*",
	"manifest.*",
	"sla.*",
	"payroll_period.*",
}

// EventSubscriptions returns the configured consumer subscriptions plus the
// curated analytics feed when the analytics client is configured. Delivery
// disabled means no subscriptions, which stops new fan-out rows.
func EventSubscriptions(cfg config.Config) ([]events.Subscription, error) {
	if !cfg.EventDeliveryEnabled {
		return nil, nil
	}
	subs, err := events.ParseSubscriptions(cfg.EventConsumers, cfg.EventConsumerSecrets)
	if err != nil {
		return nil, err
	}
	analytics := cfg.Clients[AnalyticsConsumerName]
	if cfg.AnalyticsCuratedEventsEnabled && analytics.Configured() {
		listed := false
		for _, sub := range subs {
			if sub.Name == AnalyticsConsumerName {
				listed = true
			}
		}
		if !listed {
			subs = append(subs, events.Subscription{Name: AnalyticsConsumerName, BaseURL: analytics.BaseURL,
				Patterns: append([]string(nil), AnalyticsCuratedPatterns...), Secret: analytics.Secret})
		}
	}
	// X4 (gap 60-8): realtime publication to each organization's staff
	// audience rides the same delivery machinery as an in-process consumer.
	notification := cfg.Clients["notification-service"]
	if cfg.RealtimeAudiencesEnabled && notification.Configured() && len(cfg.RealtimeEventPatterns) > 0 {
		subs = append(subs, events.Subscription{Name: realtime.ConsumerName, BaseURL: notification.BaseURL,
			Patterns: append([]string(nil), cfg.RealtimeEventPatterns...), Secret: notification.Secret})
	}
	return subs, nil
}

// SyncEventConsumers mirrors the subscriptions into the database so the
// outbox append fans out to exactly the configured consumers. Both binaries
// call it at startup.
func SyncEventConsumers(ctx context.Context, cfg config.Config, pool *pgxpool.Pool) ([]events.Subscription, error) {
	subs, err := EventSubscriptions(cfg)
	if err != nil {
		return nil, err
	}
	if err := events.NewDeliveryRepository(pool).SyncConsumers(ctx, subs); err != nil {
		return nil, err
	}
	return subs, nil
}

// OutboxPublisher chooses the outbox transport: the Redis stream when Redis
// is configured, otherwise the fan-out publisher when signed HTTP delivery
// is on (deliveries are tracked per consumer), otherwise the explicit
// disabled adapter.
func OutboxPublisher(cfg config.Config, redisClient *redis.Client) (events.Publisher, string) {
	if cfg.EventTransport == "http_outbox" {
		return events.FanoutPublisher{}, "signed http fan-out"
	}
	if redisClient != nil {
		return events.NewRedisStreamPublisher(redisClient, cfg.OutboxStreamKey), "redis stream"
	}
	if cfg.EventTransport == "redis_stream" {
		// Redis was requested but is unavailable: keep events PENDING.
		return events.DisabledPublisher{}, "disabled adapter (redis unavailable)"
	}
	if cfg.EventDeliveryEnabled {
		return events.FanoutPublisher{}, "signed http fan-out"
	}
	return events.DisabledPublisher{}, "disabled adapter"
}

// StartEventDelivery runs the signed HTTP delivery worker when delivery is
// enabled and the global integration kill switch is off.
func StartEventDelivery(ctx context.Context, cfg config.Config, pool *pgxpool.Pool,
	metrics *observability.Metrics, workers *sync.WaitGroup, subs []events.Subscription) {
	if !cfg.EventDeliveryEnabled || cfg.IntegrationsKillSwitch || len(subs) == 0 {
		return
	}
	consumers := make(map[string]events.Subscription, len(subs))
	for _, sub := range subs {
		consumers[sub.Name] = sub
	}
	worker := &events.DeliveryWorker{
		Repository:   events.NewDeliveryRepository(pool),
		Deliverer:    eventDeliverer(cfg, pool, consumers),
		Metrics:      metrics,
		Owner:        ids.New("dlv"),
		PollInterval: cfg.EventDeliveryPollInterval,
		Lease:        cfg.JobLeaseDuration,
		BatchSize:    cfg.EventDeliveryBatchSize,
		MaxAttempts:  cfg.EventDeliveryMaxAttempts,
		Environment:  cfg.AppEnv,
	}
	workers.Add(1)
	go func() { defer workers.Done(); worker.Run(ctx) }()
	logging.Notice(config.ServiceName, "signed event delivery worker started for %d consumer(s)", len(subs))
}

// eventDeliverer is the signed HTTP deliverer, with the realtime consumer
// routed to the notification-service audience publisher when enabled (X4).
func eventDeliverer(cfg config.Config, pool *pgxpool.Pool, consumers map[string]events.Subscription) events.Deliverer {
	httpDeliverer := &events.HTTPDeliverer{Client: &http.Client{Timeout: cfg.DownstreamWriteTimeout + time.Second},
		Timeout: cfg.DownstreamWriteTimeout, Consumers: consumers}
	sub, ok := consumers[realtime.ConsumerName]
	if !ok {
		return httpDeliverer
	}
	return events.RoutingDeliverer{Default: httpDeliverer, Routes: map[string]events.Deliverer{
		realtime.ConsumerName: &realtime.Deliverer{Pool: pool, Notifier: &realtime.Notifier{BaseURL: sub.BaseURL, Secret: sub.Secret,
			Client: &http.Client{Timeout: cfg.DownstreamWriteTimeout + time.Second}}},
	}}
}
