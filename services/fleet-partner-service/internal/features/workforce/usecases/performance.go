package usecases

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// GeneratePerformance computes (or replays) the snapshot of one membership
// over [start, end). The formula itself lives in models (FLEET-17.10).
func (s *Service) GeneratePerformance(ctx context.Context, t tenant.Context, membership string, start, end time.Time) (models.PerformanceSnapshot, error) {
	if e := s.gate(s.o.Flags.Performance, true); e != nil {
		return models.PerformanceSnapshot{}, e
	}
	if !end.After(start) {
		return models.PerformanceSnapshot{}, apperrors.BadRequest("Valid performance period required.", nil)
	}
	records, e := s.repo.AssignmentRecords(ctx, s.o.Pool, t.OrganizationID, membership, start, end)
	if e != nil {
		return models.PerformanceSnapshot{}, e
	}
	metrics := models.NewPerformanceMetrics()
	explained := []models.ExplainedAssignment{}
	maxVersion := map[string]int64{"MARKETPLACE": 0, "PRIVATE": 0}
	counts := map[string]int{"MARKETPLACE": 0, "PRIVATE": 0}
	for _, r := range records {
		a := models.ExplainRecord(r)
		metrics.Count(a)
		counts[a.Origin]++
		if r.Version > maxVersion[a.Origin] {
			maxVersion[a.Origin] = r.Version
		}
		if len(explained) < models.MaxExplainedAssignments {
			explained = append(explained, a)
		}
	}
	metrics.Finish()

	inputs, _ := json.Marshal(map[string]any{
		"membershipId": membership, "periodStart": start, "periodEnd": end,
		"sources": []string{"fleet_partner_provider_assignments+fleet_partner_assignment_responses",
			"fleet_partner_private_assignments+fleet_partner_private_assignment_decisions"},
		"declineCategories":      []string{"safety", "operational", "availability", "personal", "technical", "other"},
		"assignments":            explained,
		"assignmentListComplete": len(explained) == counts["MARKETPLACE"]+counts["PRIVATE"],
		"automaticPunishment":    false,
	})
	calc, _ := json.Marshal(metrics)
	explain, _ := json.Marshal(models.PerformanceExplanation)
	versions, _ := json.Marshal(map[string]any{"formula": 2,
		"marketplaceAssignmentMaxVersion": maxVersion["MARKETPLACE"], "marketplaceAssignmentCount": counts["MARKETPLACE"],
		"privateAssignmentMaxVersion": maxVersion["PRIVATE"], "privateAssignmentCount": counts["PRIVATE"]})
	v := models.PerformanceSnapshot{ID: ids.New("pfs"), OrganizationID: t.OrganizationID, MembershipID: membership,
		PeriodStart: start, PeriodEnd: end, MetricInputs: inputs, CalculatedMetrics: calc, Explanation: explain,
		SourceVersions: versions, GenerationStatus: "COMPLETE", FormulaVersion: models.PerformanceFormulaVersion, Version: 1}
	e = s.tx(ctx, func(tx pgx.Tx) error {
		stored, e := s.repo.InsertPerformanceSnapshot(ctx, tx, v)
		if errors.Is(e, pgx.ErrNoRows) {
			// Already generated: replay the stored snapshot exactly, never a
			// recomputation that could differ from what was recorded.
			replay, e := s.repo.GetPerformanceSnapshot(ctx, tx, t.OrganizationID, membership, start, end, v.FormulaVersion)
			v = replay
			return e
		}
		if e != nil {
			return e
		}
		v = stored
		return s.record(ctx, tx, t, "performance_snapshot.generated.v1", "performance_snapshot", v.ID, 1, v)
	})
	return v, e
}

// Organization summary page bounds.
const (
	DefaultPerformanceSummaryPage = 50
	MaxPerformanceSummaryPage     = 200
)

// OrganizationPerformance lists live performance summaries of the
// organization's providers over [start, end) (W4, Section 59
// GET /provider-performance). It reuses the per-provider formula: marketplace
// and private company work are both counted, and declines, expiries and
// cancellations stay separate, with safety-related declines counted apart
// for contextual review only. Nothing here ranks, suspends or penalizes.
//
// The period is required to be at most MaxPerformanceWindowDays long; the
// page is bounded and keyset-paged over memberships. A provider is listed
// only within the caller's branch scope (by home branch).
func (s *Service) OrganizationPerformance(ctx context.Context, t tenant.Context, q models.PerformanceSummaryQuery) ([]models.ProviderPerformanceSummary, *models.ProviderPerformanceSummary, error) {
	if e := s.gate(s.o.Flags.Performance, false); e != nil {
		return nil, nil, e
	}
	if !q.PeriodEnd.After(q.PeriodStart) {
		return nil, nil, apperrors.Validation("The period end must be after its start.",
			[]apperrors.FieldViolation{{Field: "to", Message: "Must be after from."}})
	}
	if q.PeriodEnd.Sub(q.PeriodStart) > time.Duration(models.MaxPerformanceWindowDays)*24*time.Hour {
		return nil, nil, apperrors.Validation("The period is too long.",
			[]apperrors.FieldViolation{{Field: "to", Message: "The period may cover at most 366 days."}})
	}
	if q.BranchID != "" && !t.BranchPermitted(q.BranchID) {
		return []models.ProviderPerformanceSummary{}, nil, nil
	}
	size := q.Limit
	if size <= 0 {
		size = DefaultPerformanceSummaryPage
	}
	if size > MaxPerformanceSummaryPage {
		size = MaxPerformanceSummaryPage
	}
	q.Limit, q.BranchScope = size+1, t.PermittedBranchIDs
	members, e := s.repo.PerformanceMembers(ctx, s.o.Pool, t.OrganizationID, q)
	if e != nil {
		return nil, nil, e
	}
	more := len(members) > size
	if more {
		members = members[:size]
	}
	ids := make([]string, 0, len(members))
	for _, m := range members {
		ids = append(ids, m.MembershipID)
	}
	records, e := s.repo.AssignmentRecordsForMembers(ctx, s.o.Pool, t.OrganizationID, ids, q.PeriodStart, q.PeriodEnd)
	if e != nil {
		return nil, nil, e
	}
	byMember := map[string][]models.AssignmentRecord{}
	for _, r := range records {
		byMember[r.MembershipID] = append(byMember[r.MembershipID], r)
	}
	out := make([]models.ProviderPerformanceSummary, 0, len(members))
	for _, m := range members {
		out = append(out, models.Summarize(m, q.PeriodStart, q.PeriodEnd, byMember[m.MembershipID]))
	}
	var last *models.ProviderPerformanceSummary
	if more {
		last = &out[len(out)-1]
	}
	return out, last, nil
}
