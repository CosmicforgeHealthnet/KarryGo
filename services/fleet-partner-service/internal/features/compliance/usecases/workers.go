package usecases

import (
	"context"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

func (s *Service) RegisterWorkers(w *jobs.Worker) {
	w.Register(models.JobComplianceSweep, s.handleComplianceSweep)
	w.Register(models.JobRestrictionReconcile, s.handleRestrictionReconcile)
}

func (s *Service) ScheduleMaintenance(ctx context.Context) error {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	orgs, err := s.repo.ActiveOrganizations(ctx)
	if err != nil {
		return err
	}
	for _, org := range orgs {
		_, err = s.o.Queue.Enqueue(ctx, s.o.Pool, jobs.EnqueueRequest{OrganizationID: org, JobType: models.JobComplianceSweep, DedupeKey: "section19:" + org + ":" + time.Now().UTC().Format("200601021504"), Payload: map[string]string{"organizationId": org}, MaxAttempts: 8})
		if err != nil {
			return err
		}
	}
	return nil
}
func (s *Service) handleRestrictionReconcile(ctx context.Context, j jobs.Job) error {
	var p struct {
		OrganizationID string `json:"organizationId"`
		RestrictionID  string `json:"restrictionId"`
	}
	if e := json.Unmarshal(j.Payload, &p); e != nil {
		return e
	}
	if p.OrganizationID != j.OrganizationID {
		return jobs.ErrTenantMismatch
	}
	return s.ProcessRestriction(ctx, p.OrganizationID, p.RestrictionID)
}

// RestrictExpiredStatuses turns every EXPIRED status of an active, blocking
// requirement (for example a required asset document whose expiry the sweep
// just recorded) into RESTRICTED with exactly one restriction, in one
// transaction with its history, audit and outbox event, then propagates the
// restrictions after commit (ASSET-004). The status leaves the EXPIRED set in
// the same transaction, so repeated sweeps never apply a second restriction;
// an active restriction makes the subject ineligible for assignment.
func (s *Service) RestrictExpiredStatuses(ctx context.Context, org string) error {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	t := tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "section19-compliance-sweep", CorrelationID: "compliance-expiry:" + org}
	var applied []string
	err := s.tx(ctx, func(tx pgx.Tx) error {
		expired, err := s.repo.LockExpiredBlockingStatuses(ctx, tx, org, 200)
		if err != nil {
			return err
		}
		for _, x := range expired {
			st := x.Status
			st.State = models.StateRestricted
			st.ReasonCodes = json.RawMessage(`["REQUIRED_EVIDENCE_EXPIRED"]`)
			st.EvaluatedAt = s.o.Now().UTC()
			if st, err = s.repo.UpdateStatus(ctx, tx, st); err != nil {
				return err
			}
			// A restriction is HIGH or CRITICAL; a blocking requirement of a
			// lower severity still blocks, at HIGH.
			severity := x.Severity
			if severity != "CRITICAL" {
				severity = "HIGH"
			}
			rr, err := s.createRestrictionTx(ctx, tx, t, models.RestrictInput{SubjectType: st.SubjectType, SubjectReference: st.SubjectReference, ReasonCode: "COMPLIANCE_" + x.RequirementCode, SourceType: "COMPLIANCE_STATUS", SourceReference: st.ID, Severity: severity})
			if err != nil {
				return err
			}
			st.RestrictionReference = rr.ID
			if err = s.repo.SetStatusRestriction(ctx, tx, st.ID, rr.ID); err != nil {
				return err
			}
			if err = s.repo.InsertStatusHistory(ctx, tx, models.StateExpired, st, t.ActorID); err != nil {
				return err
			}
			if err = s.record(ctx, tx, t, "compliance_status.evaluated.v1", "compliance_status", st.ID, st.Version, st); err != nil {
				return err
			}
			applied = append(applied, rr.ID)
		}
		return nil
	})
	if err != nil {
		return err
	}
	for _, id := range applied {
		_ = s.ProcessRestriction(ctx, org, id)
	}
	return nil
}

func (s *Service) handleComplianceSweep(ctx context.Context, j jobs.Job) error {
	var p struct {
		OrganizationID string `json:"organizationId"`
	}
	if e := json.Unmarshal(j.Payload, &p); e != nil {
		return e
	}
	if p.OrganizationID != j.OrganizationID {
		return jobs.ErrTenantMismatch
	}
	if e := s.repo.SweepStatuses(ctx, p.OrganizationID); e != nil {
		return e
	}
	if e := s.RestrictExpiredStatuses(ctx, p.OrganizationID); e != nil {
		return e
	}
	due, e := s.repo.DueRestrictionIDs(ctx, p.OrganizationID)
	if e != nil {
		return e
	}
	for _, id := range due {
		if e = s.ProcessRestriction(ctx, p.OrganizationID, id); e != nil {
			return e
		}
	}
	return nil
}
