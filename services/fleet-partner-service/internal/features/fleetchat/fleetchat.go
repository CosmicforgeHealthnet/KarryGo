// Package fleetchat turns fleet assignment moves into chat events for
// communication-service: one chat per assignment, between the fleet company
// (its staff share the company's chat, like a vendor branch) and the driver
// doing the work.
//
// The chat opens when the driver accepts and closes for good when the work is
// completed, cancelled, expired, declined or handed to another driver (a
// replacement gets its own assignment, so its own chat, and the replaced
// driver loses theirs at once). Events are appended to the outbox in the
// transaction that moved the assignment, so a chat opens or closes exactly
// when the move commits.
//
// Dispatch (bike), taxi and hauling (truck) drivers each chat as their own
// service's account.
package fleetchat

import (
	"context"
	"fmt"
	"strings"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

// driverActor is the chat account type of a driver of each service.
var driverActor = map[string]string{
	"DISPATCH": commcontract.ActorDispatch,
	"TAXI":     commcontract.ActorTaxi,
	"HAULING":  commcontract.ActorTruck,
}

// Phase is where an assignment is in its chat's life.
type Phase int

const (
	// NotYet: offered, not accepted. No chat.
	NotYet Phase = iota
	// Open: accepted and under way.
	Open
	// Closed: finished one way or another. A status this package does not
	// know counts as closed, so a new status never leaves a chat open.
	Closed
)

// PhaseOf maps an assignment status (marketplace or private) to its phase.
func PhaseOf(status string) Phase {
	switch status {
	case "CREATED", "PENDING_PROVIDER_RESPONSE":
		return NotYet
	case "ACCEPTED", "READY_FOR_EXECUTION", "EXECUTION_START_PENDING", "IN_PROGRESS", "RECONCILIATION_REQUIRED":
		return Open
	}
	return Closed
}

func closeReason(status string) string {
	if status == "COMPLETED" {
		return commcontract.CloseCompleted
	}
	return commcontract.CloseCancelled
}

// Move is one assignment status change.
type Move struct {
	AssignmentID   string
	OrganizationID string
	// ProviderID is the driver's id at their own service.
	ProviderID string
	// SourceService is DISPATCH, TAXI or HAULING.
	SourceService string
	From, To      string
	// Version is the assignment's version after the move.
	Version       int64
	CorrelationID string
}

// Append records the chat consequence of a move. Call it in the transaction
// that moved the assignment, after the update.
func Append(ctx context.Context, q database.Querier, m Move) error {
	driverType, ok := driverActor[m.SourceService]
	if !ok {
		return nil
	}
	before, after := PhaseOf(m.From), PhaseOf(m.To)
	if before == after || before == Closed || (before == NotYet && after == Closed) {
		return nil
	}
	if !commcontract.ValidRef(m.AssignmentID) || !commcontract.ValidRef(m.OrganizationID) || !commcontract.ValidRef(m.ProviderID) {
		// Without both sides there is no chat to open or close.
		return nil
	}
	var eventType string
	var payload any
	if after == Closed {
		eventType = commcontract.EventThreadClosed
		payload = commcontract.ThreadClosed{Kind: commcontract.KindFleetDriver, SourceRef: m.AssignmentID, Reason: closeReason(m.To)}
	} else {
		var legal, trading string
		if err := q.QueryRow(ctx, `SELECT legal_name, COALESCE(trading_name, '') FROM fleet_partner_organizations WHERE id = $1`, m.OrganizationID).Scan(&legal, &trading); err != nil {
			return fmt.Errorf("fleetchat: organization name: %w", err)
		}
		eventType = commcontract.EventThreadOpened
		payload = commcontract.ThreadOpened{
			Kind: commcontract.KindFleetDriver, SourceRef: m.AssignmentID, Title: Title(m.AssignmentID),
			Participants: []commcontract.Participant{
				{Slot: commcontract.SlotManager, ActorType: commcontract.ActorFleetManager, ActorID: m.OrganizationID, DisplayName: CompanyName(trading, legal)},
				// The driver's own service names them when they open chat.
				{Slot: commcontract.SlotDriver, ActorType: driverType, ActorID: m.ProviderID, DisplayName: "Driver"},
			},
		}
	}
	env, err := events.NewEnvelope(eventType, 1, "FleetAssignment", m.AssignmentID, m.Version, m.OrganizationID, m.CorrelationID, payload, false)
	if err != nil {
		return err
	}
	return events.NewOutboxRepository(q).Append(ctx, q, env)
}

// CompanyName is how drivers see the fleet: its trading name, else its legal
// name, else "Fleet". A name the chat contract refuses falls back.
func CompanyName(trading, legal string) string {
	for _, c := range []string{trading, legal} {
		if name, err := commcontract.CleanDisplayName(strings.TrimSpace(c)); err == nil {
			return name
		}
	}
	return "Fleet"
}

// Title is a short job reference for the chat header.
func Title(assignmentID string) string {
	ref := assignmentID
	if i := strings.LastIndexAny(ref, "_-"); i >= 0 && i+1 < len(ref) {
		ref = ref[i+1:]
	}
	if len(ref) > 6 {
		ref = ref[len(ref)-6:]
	}
	return "Job #" + strings.ToUpper(ref)
}
