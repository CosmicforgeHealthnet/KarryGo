// Package fleetevents is Notification's receiver for Fleet Section 61 events
// (W8, gap 60-1). Notification has no generic event-ingestion path of its
// own (it is told what to send through POST /messages), so it keeps an audit
// copy of each delivered Fleet event, once, with the payload of sensitive
// events dropped. Sending notifications from Fleet events stays Fleet's job
// through the existing message contract; nothing here sends anything, which
// also honours the contract's rule that backfilled events must never
// re-trigger customer-facing side effects.
package fleetevents

import (
	"context"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/fleetevents"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// Table is the audit inbox.
const Table = "notification_fleet_event_inbox"

// Register mounts the receiver at the root, trusting only Fleet's secret.
func Register(router gin.IRouter, fleetSecret []byte, db fleetevents.Querier) error {
	inbox, err := fleetevents.NewInbox(db, Table)
	if err != nil {
		return err
	}
	inbox.WithRedaction(fleetevents.RedactSensitive)
	handler, err := fleetevents.NewHandler("notification-service", inbox, func(context.Context, fleetevents.Envelope) (string, error) {
		return fleetevents.OutcomeRecorded, nil
	})
	if err != nil {
		return err
	}
	fleetevents.Register(router, serviceauth.Secrets{fleetevents.Producer: fleetSecret}, handler)
	return nil
}
