// Package usecases owns pricing geography administration: reads of countries,
// states, markets, zones, zone shapes and consumer mappings, and the geography
// change lifecycle (draft, submit, four-eye decision, activate).
package usecases

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/pricing-service/internal/database"
	approvalmodels "cosmicforge/logistics/services/pricing-service/internal/features/approvals/models"
	"cosmicforge/logistics/services/pricing-service/internal/features/geography/models"
	"cosmicforge/logistics/services/pricing-service/internal/features/geography/repositories"
	"cosmicforge/logistics/services/pricing-service/internal/platform/audit"
	"cosmicforge/logistics/services/pricing-service/internal/platform/canonical"
	"cosmicforge/logistics/services/pricing-service/internal/platform/ids"
	"cosmicforge/logistics/services/pricing-service/internal/platform/operators"
)

// Store is the geography persistence port.
type Store interface {
	ListCountries(ctx context.Context) ([]repositories.CountryRow, error)
	ListStates(ctx context.Context, countryCode string) ([]repositories.StateRow, error)
	ListMarkets(ctx context.Context, marketID string) ([]repositories.MarketRow, error)
	MarketByID(ctx context.Context, id string) (repositories.MarketRow, error)
	ListZones(ctx context.Context, marketID string) ([]repositories.ZoneRow, error)
	ZoneByID(ctx context.Context, id string) (repositories.ZoneRow, error)
	ListZoneVersions(ctx context.Context, zoneID string) ([]repositories.ZoneVersionRow, error)
	ListMappings(ctx context.Context, zoneID string) ([]repositories.MappingRow, error)
	InsertChange(ctx context.Context, c models.Change) (models.Change, error)
	GetChange(ctx context.Context, id string, lock bool) (models.Change, error)
	ListChanges(ctx context.Context, marketID, status string) ([]models.Change, error)
	TransitionChange(ctx context.Context, id, from, to string, expectedVersion int64, approvalRequestID, resultRef, appliedBy string) (models.Change, error)
	RecordChangeEvent(ctx context.Context, changeID string, e models.ChangeEvent) error
	ChangeEvents(ctx context.Context, changeID string) ([]models.ChangeEvent, error)
	CreateZone(ctx context.Context, zone models.Zone) error
	AddZoneVersion(ctx context.Context, version models.ZoneVersion) error
	SetZoneStatus(ctx context.Context, zoneID, status string) error
	InsertMapping(ctx context.Context, id, consumerService, consumerZoneID, pricingZoneID, createdBy string, validFrom time.Time) error
}

// Approvals is the four-eye approval port (the approvals feature's usecases).
type Approvals interface {
	Request(ctx context.Context, subjectType, subjectID, subjectHash, requestedBy, reason string) (string, error)
	DecideForSubject(ctx context.Context, subjectType, subjectID, decidedBy, reason, decision string) error
	ApprovedFor(ctx context.Context, subjectType, subjectID, subjectHash string) (approvalmodels.Request, error)
}

// Operators authorizes the person acting: pricing's operator register, or
// Centralized Admin (HQ) when the admin bridge forwarded an HQ approval.
type Operators interface {
	AuthorizeOperator(ctx context.Context, performedBy, role string) error
}

// Options wires the service.
type Options struct {
	Pool      *pgxpool.Pool
	Store     func(database.Querier) Store
	Approvals func(database.Querier) Approvals
	Operators Operators
	Audit     audit.PostgresRecorder
	Now       func() time.Time
}

// Service is geography administration.
type Service struct {
	pool      *pgxpool.Pool
	storeFor  func(database.Querier) Store
	approvals func(database.Querier) Approvals
	operators Operators
	audit     audit.PostgresRecorder
	now       func() time.Time
}

// NewService builds the service.
func NewService(opts Options) *Service {
	now := opts.Now
	if now == nil {
		now = func() time.Time { return time.Now().UTC() }
	}
	return &Service{pool: opts.Pool, storeFor: opts.Store, approvals: opts.Approvals, operators: opts.Operators, audit: opts.Audit, now: now}
}

func (s *Service) store() Store { return s.storeFor(s.pool) }

func (s *Service) inTx(ctx context.Context, fn func(Store, Approvals, database.Querier) error) error {
	return database.WithinTx(ctx, s.pool, func(tx pgx.Tx) error {
		return fn(s.storeFor(tx), s.approvals(tx), tx)
	})
}

// Reads.

func (s *Service) Countries(ctx context.Context) ([]repositories.CountryRow, error) {
	return s.store().ListCountries(ctx)
}
func (s *Service) States(ctx context.Context, countryCode string) ([]repositories.StateRow, error) {
	return s.store().ListStates(ctx, strings.TrimSpace(countryCode))
}
func (s *Service) Markets(ctx context.Context, marketID string) ([]repositories.MarketRow, error) {
	return s.store().ListMarkets(ctx, marketID)
}
func (s *Service) Market(ctx context.Context, id string) (repositories.MarketRow, error) {
	return s.store().MarketByID(ctx, id)
}
func (s *Service) Zones(ctx context.Context, marketID string) ([]repositories.ZoneRow, error) {
	if _, err := s.store().MarketByID(ctx, marketID); err != nil {
		return nil, err
	}
	return s.store().ListZones(ctx, marketID)
}
func (s *Service) Zone(ctx context.Context, id string) (repositories.ZoneRow, error) {
	return s.store().ZoneByID(ctx, id)
}
func (s *Service) ZoneVersions(ctx context.Context, zoneID string) ([]repositories.ZoneVersionRow, error) {
	if _, err := s.store().ZoneByID(ctx, zoneID); err != nil {
		return nil, err
	}
	return s.store().ListZoneVersions(ctx, zoneID)
}
func (s *Service) Mappings(ctx context.Context, zoneID string) ([]repositories.MappingRow, error) {
	if _, err := s.store().ZoneByID(ctx, zoneID); err != nil {
		return nil, err
	}
	return s.store().ListMappings(ctx, zoneID)
}
func (s *Service) Changes(ctx context.Context, marketID, status string) ([]models.Change, error) {
	return s.store().ListChanges(ctx, marketID, strings.TrimSpace(status))
}

// ChangeDetail is a change with its lifecycle.
type ChangeDetail struct {
	models.Change
	Events []models.ChangeEvent `json:"events"`
}

func (s *Service) Change(ctx context.Context, id string) (ChangeDetail, error) {
	change, err := s.store().GetChange(ctx, id, false)
	if err != nil {
		return ChangeDetail{}, err
	}
	events, err := s.store().ChangeEvents(ctx, id)
	if err != nil {
		return ChangeDetail{}, err
	}
	return ChangeDetail{Change: change, Events: events}, nil
}

// Actor is who acts and through which caller.
type Actor struct {
	PerformedBy, Caller, Reason, RequestID string
}

func (a Actor) valid() error {
	if strings.TrimSpace(a.PerformedBy) == "" || strings.TrimSpace(a.Reason) == "" {
		return fmt.Errorf("%w: performed_by and reason are required", models.ErrInvalidChange)
	}
	return nil
}

func hqApprovalID(ctx context.Context) string {
	if hq, ok := operators.HQApprovalFrom(ctx); ok {
		return hq.ID
	}
	return ""
}

// DraftInput proposes a change.
type DraftInput struct {
	Kind     string
	MarketID string
	Payload  json.RawMessage
}

// Draft stores a change exactly as it will apply.
func (s *Service) Draft(ctx context.Context, actor Actor, in DraftInput) (models.Change, error) {
	if err := actor.valid(); err != nil {
		return models.Change{}, err
	}
	if err := s.operators.AuthorizeOperator(ctx, actor.PerformedBy, operators.RoleEditor); err != nil {
		return models.Change{}, err
	}
	payload, err := models.DecodeChangePayload(in.Kind, in.Payload, s.now())
	if err != nil {
		return models.Change{}, err
	}
	if _, err := s.store().MarketByID(ctx, in.MarketID); err != nil {
		return models.Change{}, err
	}
	if payload.ZoneID != "" {
		zone, err := s.store().ZoneByID(ctx, payload.ZoneID)
		if err != nil {
			return models.Change{}, err
		}
		if zone.MarketID != in.MarketID {
			return models.Change{}, fmt.Errorf("%w: zone %s is not in market %s", models.ErrInvalidChange, payload.ZoneID, in.MarketID)
		}
	}
	encoded, err := canonical.Marshal(payload)
	if err != nil {
		return models.Change{}, fmt.Errorf("%w: %v", models.ErrInvalidChange, err)
	}
	hash, err := canonical.Hash(payload)
	if err != nil {
		return models.Change{}, err
	}
	change := models.Change{ID: ids.New(ids.PrefixGeoChange), Kind: in.Kind, MarketID: in.MarketID, ZoneID: payload.ZoneID, Payload: encoded, PayloadHash: hash, CreatedBy: actor.PerformedBy, Reason: actor.Reason}
	var stored models.Change
	err = s.inTx(ctx, func(store Store, _ Approvals, q database.Querier) error {
		var err error
		if stored, err = store.InsertChange(ctx, change); err != nil {
			return err
		}
		if err := store.RecordChangeEvent(ctx, stored.ID, models.ChangeEvent{Action: "DRAFTED", ToStatus: models.ChangeDraft, PerformedBy: actor.PerformedBy, Reason: actor.Reason, HQApprovalID: hqApprovalID(ctx)}); err != nil {
			return err
		}
		return s.record(ctx, q, actor, "GEOGRAPHY_CHANGE_DRAFTED", stored, nil, map[string]any{"status": models.ChangeDraft, "kind": stored.Kind, "payload_hash": stored.PayloadHash})
	})
	return stored, err
}

func (s *Service) record(ctx context.Context, q database.Querier, actor Actor, action string, change models.Change, before, after map[string]any) error {
	if after == nil {
		after = map[string]any{}
	}
	if id := hqApprovalID(ctx); id != "" {
		after["hq_approval_id"] = id
	}
	return s.audit.Record(ctx, q, audit.Entry{ActorCaller: actor.Caller, PerformedBy: actor.PerformedBy, Action: action, SubjectType: "geography_change", SubjectID: change.ID, Reason: actor.Reason, Before: before, After: after, RequestID: actor.RequestID})
}

// Submit opens the four-eye approval for a draft.
func (s *Service) Submit(ctx context.Context, actor Actor, id string, expectedVersion int64) (models.Change, error) {
	if err := actor.valid(); err != nil {
		return models.Change{}, err
	}
	if err := s.operators.AuthorizeOperator(ctx, actor.PerformedBy, operators.RoleEditor); err != nil {
		return models.Change{}, err
	}
	var out models.Change
	err := s.inTx(ctx, func(store Store, approvals Approvals, q database.Querier) error {
		change, err := lockedAt(ctx, store, id, models.ChangeDraft, expectedVersion)
		if err != nil {
			return err
		}
		requestID, err := approvals.Request(ctx, approvalmodels.SubjectGeographyChange, id, change.PayloadHash, actor.PerformedBy, actor.Reason)
		if err != nil {
			return err
		}
		if out, err = store.TransitionChange(ctx, id, models.ChangeDraft, models.ChangeSubmitted, expectedVersion, requestID, "", ""); err != nil {
			return err
		}
		if err := store.RecordChangeEvent(ctx, id, models.ChangeEvent{Action: "SUBMITTED", FromStatus: models.ChangeDraft, ToStatus: models.ChangeSubmitted, PerformedBy: actor.PerformedBy, Reason: actor.Reason, HQApprovalID: hqApprovalID(ctx)}); err != nil {
			return err
		}
		return s.record(ctx, q, actor, "GEOGRAPHY_CHANGE_SUBMITTED", out, map[string]any{"status": models.ChangeDraft}, map[string]any{"status": models.ChangeSubmitted, "approval_request_id": requestID})
	})
	return out, err
}

// Decide approves or rejects a submitted change. The recorded approver is the
// HQ approver when HQ approved it, else the operator; the database refuses an
// approver who requested the change (pricing_reject_self_approval).
func (s *Service) Decide(ctx context.Context, actor Actor, id string, expectedVersion int64, approve bool) (models.Change, error) {
	if err := actor.valid(); err != nil {
		return models.Change{}, err
	}
	if err := s.operators.AuthorizeOperator(ctx, actor.PerformedBy, operators.RoleApprover); err != nil {
		return models.Change{}, err
	}
	decidedBy := actor.PerformedBy
	if hq, ok := operators.HQApprovalFrom(ctx); ok {
		decidedBy = hq.Approver
	}
	to, decision, action := models.ChangeRejected, approvalmodels.StatusRejected, "GEOGRAPHY_CHANGE_REJECTED"
	if approve {
		to, decision, action = models.ChangeApproved, approvalmodels.StatusApproved, "GEOGRAPHY_CHANGE_APPROVED"
	}
	var out models.Change
	err := s.inTx(ctx, func(store Store, approvals Approvals, q database.Querier) error {
		if _, err := lockedAt(ctx, store, id, models.ChangeSubmitted, expectedVersion); err != nil {
			return err
		}
		if err := approvals.DecideForSubject(ctx, approvalmodels.SubjectGeographyChange, id, decidedBy, actor.Reason, decision); err != nil {
			return err
		}
		var err error
		if out, err = store.TransitionChange(ctx, id, models.ChangeSubmitted, to, expectedVersion, "", "", ""); err != nil {
			return err
		}
		if err := store.RecordChangeEvent(ctx, id, models.ChangeEvent{Action: strings.TrimPrefix(action, "GEOGRAPHY_CHANGE_"), FromStatus: models.ChangeSubmitted, ToStatus: to, PerformedBy: actor.PerformedBy, Reason: actor.Reason, HQApprovalID: hqApprovalID(ctx)}); err != nil {
			return err
		}
		return s.record(ctx, q, actor, action, out, map[string]any{"status": models.ChangeSubmitted}, map[string]any{"status": to, "decided_by": decidedBy})
	})
	return out, err
}

// Activate applies an approved change once, in one transaction.
func (s *Service) Activate(ctx context.Context, actor Actor, id string, expectedVersion int64) (models.Change, error) {
	if err := actor.valid(); err != nil {
		return models.Change{}, err
	}
	if err := s.operators.AuthorizeOperator(ctx, actor.PerformedBy, operators.RoleApprover); err != nil {
		return models.Change{}, err
	}
	var out models.Change
	err := s.inTx(ctx, func(store Store, approvals Approvals, q database.Querier) error {
		change, err := lockedAt(ctx, store, id, models.ChangeApproved, expectedVersion)
		if err != nil {
			return err
		}
		// The approval must still be for exactly this payload.
		if _, err := approvals.ApprovedFor(ctx, approvalmodels.SubjectGeographyChange, id, change.PayloadHash); err != nil {
			return err
		}
		resultRef, err := s.apply(ctx, store, change, actor.PerformedBy)
		if err != nil {
			return err
		}
		if out, err = store.TransitionChange(ctx, id, models.ChangeApproved, models.ChangeApplied, expectedVersion, "", resultRef, actor.PerformedBy); err != nil {
			return err
		}
		if err := store.RecordChangeEvent(ctx, id, models.ChangeEvent{Action: "ACTIVATED", FromStatus: models.ChangeApproved, ToStatus: models.ChangeApplied, PerformedBy: actor.PerformedBy, Reason: actor.Reason, HQApprovalID: hqApprovalID(ctx)}); err != nil {
			return err
		}
		return s.record(ctx, q, actor, "GEOGRAPHY_CHANGE_ACTIVATED", out, map[string]any{"status": models.ChangeApproved}, map[string]any{"status": models.ChangeApplied, "result_ref": resultRef})
	})
	return out, err
}

func lockedAt(ctx context.Context, store Store, id, status string, expectedVersion int64) (models.Change, error) {
	change, err := store.GetChange(ctx, id, true)
	if err != nil {
		return models.Change{}, err
	}
	if change.Version != expectedVersion {
		return models.Change{}, fmt.Errorf("%w: %s is at version %d", models.ErrStaleChange, id, change.Version)
	}
	if change.Status != status {
		return models.Change{}, fmt.Errorf("%w: %s is %s, not %s", models.ErrChangeState, id, change.Status, status)
	}
	return change, nil
}

func (s *Service) apply(ctx context.Context, store Store, change models.Change, performedBy string) (string, error) {
	payload, err := models.DecodeChangePayload(change.Kind, change.Payload, time.Time{})
	if err != nil {
		return "", err
	}
	shapeVersion := func(zoneID string) (string, error) {
		raw, err := canonical.Marshal(payload.Shape)
		if err != nil {
			return "", err
		}
		hash, err := canonical.Hash(payload.Shape)
		if err != nil {
			return "", err
		}
		id := ids.New(ids.PrefixZoneVersion)
		return id, store.AddZoneVersion(ctx, models.ZoneVersion{ID: id, ZoneID: zoneID, Shape: raw, ShapeHash: hash, CreatedBy: performedBy})
	}
	switch change.Kind {
	case models.ChangeZoneCreate:
		zoneID := ids.New(ids.PrefixZone)
		if err := store.CreateZone(ctx, models.Zone{ID: zoneID, MarketID: change.MarketID, Code: payload.Code, Name: payload.Name}); err != nil {
			return "", err
		}
		if _, err := shapeVersion(zoneID); err != nil {
			return "", err
		}
		return zoneID, nil
	case models.ChangeZoneShape:
		return shapeVersion(payload.ZoneID)
	case models.ChangeZoneStatus:
		return payload.ZoneID, store.SetZoneStatus(ctx, payload.ZoneID, payload.Status)
	case models.ChangeZoneMapping:
		validFrom, err := time.Parse(time.RFC3339, payload.ValidFrom)
		if err != nil {
			return "", err
		}
		if validFrom.Before(s.now().Add(-time.Minute)) {
			// Activated too late: the approved start has passed and applying
			// it now would back-date the mapping.
			return "", fmt.Errorf("%w: valid_from has passed; draft a new mapping", models.ErrChangeState)
		}
		id := ids.New(ids.PrefixZoneMapping)
		return id, store.InsertMapping(ctx, id, payload.ConsumerService, payload.ConsumerZoneID, payload.ZoneID, performedBy, validFrom)
	}
	return "", fmt.Errorf("%w: kind %s", models.ErrInvalidChange, change.Kind)
}
