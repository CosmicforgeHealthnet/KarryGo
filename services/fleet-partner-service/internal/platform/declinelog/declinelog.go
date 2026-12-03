// Package declinelog appends provider decline events (spec 57.2
// provider_decline_events) from every decline path: marketplace
// assignments, organization offers and private assignments. Each path calls
// Record inside the transaction that records the decline itself, so the
// event exists exactly when the decline does.
//
// Declines are a welfare and operations signal, never a sanction. This
// package only appends; nothing in it updates, deletes or scores a row.
package declinelog

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Source types.
const (
	SourceMarketplaceAssignment = "MARKETPLACE_ASSIGNMENT"
	SourceOrganizationOffer     = "ORGANIZATION_OFFER"
	SourcePrivateAssignment     = "PRIVATE_ASSIGNMENT"
)

// Event is one decline.
type Event struct {
	OrganizationID string
	MembershipID   string
	AssignmentID   string // empty for an offer decline
	ReasonCode     string
	ReasonText     string
	SafetyRelated  bool
	SourceType     string
	SourceID       string
	OccurredAt     time.Time // zero means now
	Metadata       map[string]any
}

// SafetyReason reports whether a reason code names a safety concern. A path
// that has its own typed classification ORs this in, so no safety decline
// is ever recorded as an ordinary one.
func SafetyReason(code string) bool {
	upper := strings.ToUpper(code)
	return strings.Contains(upper, "UNSAFE") || strings.Contains(upper, "DEFECT") || strings.Contains(upper, "SAFETY")
}

// Record appends the event. A repeat for the same source is a no-op, so a
// replayed decline never produces a second row.
func Record(ctx context.Context, q database.Querier, e Event) error {
	if e.OrganizationID == "" || e.MembershipID == "" || e.SourceType == "" || e.SourceID == "" {
		return fmt.Errorf("declinelog: organization, membership and source are required")
	}
	metadata := e.Metadata
	if metadata == nil {
		metadata = map[string]any{}
	}
	raw, err := json.Marshal(metadata)
	if err != nil {
		return fmt.Errorf("declinelog: metadata: %w", err)
	}
	occurred := e.OccurredAt
	if occurred.IsZero() {
		occurred = time.Now().UTC()
	}
	var assignment *string
	if e.AssignmentID != "" {
		assignment = &e.AssignmentID
	}
	_, err = q.Exec(ctx, `INSERT INTO fleet_partner_provider_decline_events
		(id, organization_id, membership_id, assignment_id, reason_code, reason_text, safety_related,
		 source_type, source_id, occurred_at, metadata)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
		ON CONFLICT (source_type, source_id) DO NOTHING`,
		ids.New("pde"), e.OrganizationID, e.MembershipID, assignment, e.ReasonCode, e.ReasonText,
		e.SafetyRelated || SafetyReason(e.ReasonCode), e.SourceType, e.SourceID, occurred, raw)
	if err != nil {
		return fmt.Errorf("declinelog: record: %w", err)
	}
	return nil
}
