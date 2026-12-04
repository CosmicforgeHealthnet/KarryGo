// Package deadletters reads and resolves the generic dead-letter register
// (spec 57.7 dead_letter_messages). Database triggers on the jobs, outbox,
// inbox and webhook-delivery tables (000126) and on the feature operation
// tables listed in sourceTables (000142) open an entry whenever a record enters
// its dead-letter state and resolve it when a replay takes the record out;
// this package lets a platform operator list entries and resolve one with a
// note, audited in the same transaction.
package deadletters

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// ErrNotFound means no unresolved entry has the id.
var ErrNotFound = errors.New("deadletters: unresolved entry not found")

// ErrUnknownSource means a listing filtered on a source type the register
// does not hold.
var ErrUnknownSource = errors.New("deadletters: unknown source type")

// sourceTables names the table each source type is mirrored from. The
// generic sources (000126) and the feature sources (X2, 000142) share one
// register so an operator sees every terminal failure in one place.
var sourceTables = map[string]string{
	"JOB":                        "fleet_partner_jobs",
	"OUTBOX":                     "fleet_partner_outbox",
	"INBOX":                      "fleet_partner_inbox",
	"WEBHOOK_DELIVERY":           "fleet_partner_webhook_deliveries",
	"CRM_NOTIFICATION":           "fleet_partner_crm_notification_operations",
	"FINANCE_OPERATION":          "fleet_partner_finance_operations",
	"PROVIDER_ALLOCATION":        "fleet_partner_provider_allocation_instructions",
	"PROVIDER_WITHDRAWAL":        "fleet_partner_provider_withdrawal_requests",
	"FINANCIAL_POSTING":          "fleet_partner_financial_posting_operations",
	"EXPORT":                     "fleet_partner_export_jobs",
	"IMPORT":                     "fleet_partner_bulk_imports",
	"DOCUMENT_RECONCILIATION":    "fleet_partner_document_reconciliation_cases",
	"DOCUMENT_DELETION":          "fleet_partner_document_deletion_requests",
	"SYNCHRONIZATION_CASE":       "fleet_partner_synchronization_cases",
	"SYNCHRONIZATION_PROJECTION": "fleet_partner_synchronization_projections",
	"SYNCHRONIZATION_EVENT":      "fleet_partner_synchronization_dead_letters",
	"EVENT_DELIVERY":             "fleet_partner_event_deliveries",
}

// SourceTypes lists every source type the register mirrors.
func SourceTypes() []string {
	out := make([]string, 0, len(sourceTables))
	for k := range sourceTables {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// ErrInvalid means the resolution note is missing or too long.
var ErrInvalid = errors.New("deadletters: a resolution note of 1-1000 characters is required")

// platformOrganization is the organization the audit trail requires for a
// platform-scoped (organization-less) record, as serviceauth uses.
const platformOrganization = "PLATFORM"

// Message is one register entry.
type Message struct {
	ID              string         `json:"id"`
	SourceType      string         `json:"sourceType"`
	SourceTable     string         `json:"sourceTable"`
	SourceID        string         `json:"sourceId"`
	OrganizationID  string         `json:"organizationId,omitempty"`
	Category        string         `json:"category"`
	PayloadRedacted map[string]any `json:"payloadRedacted"`
	ErrorCode       string         `json:"errorCode"`
	Attempts        int            `json:"attempts"`
	FirstFailedAt   time.Time      `json:"firstFailedAt"`
	LastFailedAt    time.Time      `json:"lastFailedAt"`
	ResolvedAt      *time.Time     `json:"resolvedAt,omitempty"`
	ResolvedBy      string         `json:"resolvedBy,omitempty"`
	ResolutionNote  string         `json:"resolutionNote,omitempty"`
}

// Filter narrows a listing. Resolved false lists open entries only.
type Filter struct {
	SourceType     string
	OrganizationID string
	Resolved       bool
	Limit          int
}

// Repository is the PostgreSQL register.
type Repository struct {
	pool  *pgxpool.Pool
	audit *audit.Recorder
}

// NewRepository builds the register.
func NewRepository(pool *pgxpool.Pool) *Repository {
	return &Repository{pool: pool, audit: audit.NewRecorder()}
}

const columns = `id,source_type,source_id,COALESCE(organization_id,''),category,payload_redacted,error_code,attempts,first_failed_at,last_failed_at,resolved_at,resolved_by,resolution_note`

func scan(row pgx.Row) (Message, error) {
	var m Message
	err := row.Scan(&m.ID, &m.SourceType, &m.SourceID, &m.OrganizationID, &m.Category, &m.PayloadRedacted, &m.ErrorCode,
		&m.Attempts, &m.FirstFailedAt, &m.LastFailedAt, &m.ResolvedAt, &m.ResolvedBy, &m.ResolutionNote)
	m.SourceTable = sourceTables[m.SourceType]
	return m, err
}

// List returns entries, most recently failed first.
func (r *Repository) List(ctx context.Context, f Filter) ([]Message, error) {
	if f.Limit <= 0 || f.Limit > 200 {
		f.Limit = 100
	}
	if f.SourceType != "" {
		if _, ok := sourceTables[strings.ToUpper(f.SourceType)]; !ok {
			return nil, ErrUnknownSource
		}
	}
	rows, err := r.pool.Query(ctx, `SELECT `+columns+` FROM fleet_partner_dead_letter_messages
		WHERE ($1='' OR source_type=$1) AND ($2='' OR organization_id=$2) AND ((resolved_at IS NOT NULL)=$3)
		ORDER BY last_failed_at DESC, id LIMIT $4`, strings.ToUpper(f.SourceType), f.OrganizationID, f.Resolved, f.Limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Message{}
	for rows.Next() {
		m, err := scan(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// Resolve closes one open entry with the operator's note and audits it.
// It does not replay the source record: replay stays a separate,
// source-specific operation.
func (r *Repository) Resolve(ctx context.Context, id, operator, note, requestID string) (Message, error) {
	note = strings.TrimSpace(note)
	if note == "" || len(note) > 1000 {
		return Message{}, ErrInvalid
	}
	var out Message
	err := database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		m, err := scan(tx.QueryRow(ctx, `UPDATE fleet_partner_dead_letter_messages SET resolved_at=now(),resolved_by=$2,resolution_note=$3
			WHERE id=$1 AND resolved_at IS NULL RETURNING `+columns, id, operator, note))
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		} else if err != nil {
			return err
		}
		org := m.OrganizationID
		if org == "" {
			org = platformOrganization
		}
		if err := r.audit.Record(ctx, tx, audit.Entry{OrganizationID: org, ActorType: string(tenant.ActorTypePlatformService),
			ActorID: operator, Action: "dead_letter.resolved", ResourceType: "dead_letter_message", ResourceID: m.ID,
			NewValues: map[string]any{"sourceType": m.SourceType, "sourceId": m.SourceID}, Reason: note,
			RequestID: requestID, CorrelationID: m.ID}); err != nil {
			return err
		}
		out = m
		return nil
	})
	return out, err
}
