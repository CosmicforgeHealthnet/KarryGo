// Package fleetevents is Analytics' receiver for Fleet Section 61 events (W8,
// gap 60-1). Fleet delivers every subscribed event to
// POST /internal/fleet-events/v1/events; Analytics keeps a curated copy of
// each one, once, for reporting: identity, type, aggregate, organization,
// time and metadata always, the payload only when it is neither confidential,
// restricted nor personal data.
package fleetevents

import (
	"context"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// Table is the curated event store.
const Table = "analytics_fleet_events"

// NewHandler builds the receiver over db.
func NewHandler(db fleetevents.Querier) (*fleetevents.Handler, error) {
	inbox, err := fleetevents.NewInbox(db, Table)
	if err != nil {
		return nil, err
	}
	inbox.WithRedaction(fleetevents.RedactSensitive)
	return fleetevents.NewHandler("analytics-service", inbox, func(context.Context, fleetevents.Envelope) (string, error) {
		// Storing the curated row is the whole effect; the handler writes it.
		return fleetevents.OutcomeRecorded, nil
	})
}

// Register mounts the receiver at the root, trusting only Fleet's secret.
func Register(router gin.IRouter, secrets serviceauth.Secrets, db fleetevents.Querier) error {
	handler, err := NewHandler(db)
	if err != nil {
		return err
	}
	fleetevents.Register(router, serviceauth.Secrets{fleetevents.Producer: secrets[fleetevents.Producer]}, handler)
	return nil
}
