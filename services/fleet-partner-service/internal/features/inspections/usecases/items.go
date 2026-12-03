package usecases

import (
	"context"
	"encoding/json"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// checklist loads and parses the inspection template's checklist.
func (s *Service) checklist(ctx context.Context, t tenant.Context, templateID string) ([]models.ChecklistItem, error) {
	tpl, e := s.GetTemplate(ctx, t, templateID)
	if e != nil {
		return nil, e
	}
	var items []models.ChecklistItem
	if e = json.Unmarshal(tpl.ChecklistItems, &items); e != nil || len(items) == 0 {
		return nil, apperrors.BadRequest("Inspection template checklist is invalid.", e)
	}
	return items, nil
}

// RecordItems records checklist item results and evidence on an open
// inspection (W4, Section 59 POST /inspections/{id}/items).
//
// Each item code must belong to the inspection's template and may appear once
// per request. A code recorded earlier is replaced (upsert per item code), so
// an inspector can correct an answer or add evidence until completion; after
// completion the inspection is closed and recording is refused, which the
// database trigger enforces as well. Every evidence reference is validated
// with Media now rather than at completion. Recording advances the
// inspection's version, so a completion prepared against an older item set
// fails its expected-version check.
func (s *Service) RecordItems(ctx context.Context, t tenant.Context, id string, in models.RecordItemsInput) (models.RecordItemsResult, error) {
	var out models.RecordItemsResult
	if e := s.gate(s.o.Flags.Inspections, true); e != nil {
		return out, e
	}
	old, e := s.GetInspection(ctx, t, id)
	if e != nil {
		return out, e
	}
	if len(in.Items) == 0 || len(in.Items) > models.MaxItemsPerRecord {
		return out, apperrors.Validation("Between 1 and 200 items are required.",
			[]apperrors.FieldViolation{{Field: "items", Message: "Provide between 1 and 200 item results."}})
	}
	items, e := s.checklist(ctx, t, old.TemplateID)
	if e != nil {
		return out, e
	}
	known := map[string]bool{}
	for _, it := range items {
		known[it.Code] = true
	}
	seen := map[string]bool{}
	var violations []apperrors.FieldViolation
	for i, it := range in.Items {
		code := strings.TrimSpace(it.ItemCode)
		field := "items[" + strconv.Itoa(i) + "]"
		switch {
		case code == "" || !known[code]:
			violations = append(violations, apperrors.FieldViolation{Field: field + ".itemCode", Message: "Not an item of this inspection's checklist."})
		case seen[code]:
			violations = append(violations, apperrors.FieldViolation{Field: field + ".itemCode", Message: "Recorded more than once in this request."})
		case it.Passed == nil:
			violations = append(violations, apperrors.FieldViolation{Field: field + ".passed", Message: "Required."})
		}
		seen[code] = true
	}
	if len(violations) > 0 {
		return out, apperrors.Validation("Check the inspection items.", violations)
	}
	for _, it := range in.Items {
		for _, mid := range it.EvidenceMediaIDs {
			if x := s.o.Assets.ValidateMedia(ctx, t, mid); x != nil {
				return out, x
			}
		}
	}
	e = s.tx(ctx, func(tx pgx.Tx) error {
		current, x := s.repo.LockInspection(ctx, tx, t.OrganizationID, id)
		if x != nil {
			return apperrors.NotFound("Resource not found.", x)
		}
		if current.Status != "DRAFT" && current.Status != "IN_PROGRESS" {
			return apperrors.Conflict("The inspection is no longer open; its items can no longer be recorded.", nil)
		}
		if in.ExpectedVersion > 0 && in.ExpectedVersion != current.Version {
			return apperrors.Conflict("The inspection changed since it was read.", nil)
		}
		codes := make([]string, 0, len(in.Items))
		for _, it := range in.Items {
			evidence := it.EvidenceMediaIDs
			if evidence == nil {
				evidence = []string{}
			}
			if _, x = s.repo.UpsertItemRecord(ctx, tx, t.OrganizationID, models.ItemRecord{InspectionID: id,
				ItemCode: strings.TrimSpace(it.ItemCode), Passed: *it.Passed, Advisory: it.Advisory,
				EvidenceMediaIDs: evidence, Note: strings.TrimSpace(it.Note), RecordedBy: t.ActorID}); x != nil {
				return x
			}
			codes = append(codes, strings.TrimSpace(it.ItemCode))
		}
		if out.Inspection, x = s.repo.TouchInspection(ctx, tx, t.OrganizationID, id); x != nil {
			return x
		}
		if out.Items, x = s.repo.ListItemRecords(ctx, tx, t.OrganizationID, id); x != nil {
			return x
		}
		return s.record(ctx, tx, t, "inspection.item_recorded.v1", "inspection", id, out.Inspection.Version,
			map[string]any{"inspectionId": id, "assetId": out.Inspection.AssetID, "itemCodes": codes,
				"recordedItemCount": len(out.Items)})
	})
	return out, e
}
