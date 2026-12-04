package app

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	auditrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/audit/repositories"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	governancerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/repositories"
	governanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// privacySubjectExporter serves the PRIVACY_SUBJECT dataset: every
// organization-held personal field of one privacy subject, read through the
// governance use case (spec 56). Only an approved privacy EXPORT request can
// create such a job.
type privacySubjectExporter struct{ governance *governanceusecases.Service }

func (privacySubjectExporter) Type() string { return "PRIVACY_SUBJECT" }

func (privacySubjectExporter) Columns() []string {
	return []string{"category", "recordId", "field", "value"}
}

func (a privacySubjectExporter) Rows(ctx context.Context, t tenant.Context, filters map[string]any, maxRows int) ([][]string, error) {
	subjectType, _ := filters["subjectType"].(string)
	reference, _ := filters["subjectReference"].(string)
	data, err := a.governance.CollectSubjectData(ctx, t.OrganizationID, subjectType, reference, maxRows)
	if err != nil {
		return nil, err
	}
	rows := make([][]string, 0, len(data))
	for _, d := range data {
		rows = append(rows, []string{d.Category, d.RecordID, d.Field, d.Value})
	}
	return rows, nil
}

// auditEventsExporter serves the AUDIT_EVENTS dataset (spec 64.3): the
// organization's audit log within an optional from/to window (default the
// last 90 days), without before/after summaries or network metadata.
type auditEventsExporter struct{ audit *auditrepos.Repository }

func (auditEventsExporter) Type() string { return "AUDIT_EVENTS" }

func (auditEventsExporter) Columns() []string {
	return []string{"id", "occurredAt", "actorType", "actorId", "action", "resourceType", "resourceId", "outcome", "reason", "requestId", "correlationId"}
}

func (a auditEventsExporter) Rows(ctx context.Context, t tenant.Context, filters map[string]any, maxRows int) ([][]string, error) {
	filter := auditrepos.ListFilter{OrganizationID: t.OrganizationID, PermittedBranchIDs: t.PermittedBranchIDs, Limit: auditrepos.MaxLimit}
	filter.Action, _ = filters["action"].(string)
	filter.ActorID, _ = filters["actorId"].(string)
	filter.From = time.Now().Add(-auditrepos.MaxDateRange)
	if raw, _ := filters["from"].(string); raw != "" {
		if v, err := time.Parse(time.RFC3339, raw); err == nil {
			filter.From = v
		}
	}
	if raw, _ := filters["to"].(string); raw != "" {
		if v, err := time.Parse(time.RFC3339, raw); err == nil {
			filter.To = v
		}
	}
	var rows [][]string
	for len(rows) < maxRows {
		records, _, err := a.audit.List(ctx, filter)
		if err != nil {
			return nil, err
		}
		for _, r := range records {
			rows = append(rows, []string{r.ID, r.OccurredAt.UTC().Format(time.RFC3339Nano), r.ActorType, r.ActorID, r.Action,
				r.ResourceType, r.ResourceID, r.Outcome, r.Reason, r.RequestID, r.CorrelationID})
			if len(rows) >= maxRows {
				break
			}
		}
		if len(records) < filter.Limit {
			break
		}
		last := records[len(records)-1]
		filter.BeforeOccurredAt, filter.BeforeID = last.OccurredAt, last.ID
	}
	return rows, nil
}

// NewW5Exporters returns the W5 export adapters.
func NewW5Exporters(pool *pgxpool.Pool) map[string]exportsusecases.Exporter {
	collector := governanceusecases.NewService(governanceusecases.Options{Store: governancerepos.NewRepository(pool)})
	return map[string]exportsusecases.Exporter{
		"PRIVACY_SUBJECT": privacySubjectExporter{governance: collector},
		"AUDIT_EVENTS":    auditEventsExporter{audit: auditrepos.NewRepository(pool)},
	}
}

// privacyExportRequester adapts the export service to the governance port.
type privacyExportRequester struct{ exports *exportsusecases.Service }

func (p privacyExportRequester) RequestSubjectExport(ctx context.Context, organizationID, privacyRequestID, subjectType, subjectReference string) (string, error) {
	job, err := p.exports.RequestSystemExport(ctx, organizationID, "PRIVACY_SUBJECT",
		map[string]any{"privacyRequestId": privacyRequestID, "subjectType": subjectType, "subjectReference": subjectReference},
		"privacy-request:"+privacyRequestID, "privacy-worker")
	if err != nil {
		return "", err
	}
	return job.ID, nil
}
