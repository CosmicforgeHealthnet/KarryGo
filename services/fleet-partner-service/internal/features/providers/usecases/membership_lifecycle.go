package usecases

import (
	"context"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/concurrency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Section 58.2 membership lifecycle commands and workers.

// transitionWith moves a membership inside one transaction (history, audit,
// outbox event) and runs extra inside the same transaction.
func (s *Service) transitionWith(ctx context.Context, t tenant.Context, membership *models.Membership, target, reasonCode string, expected int64, extra func(pgx.Tx) error) error {
	if !models.CanTransition(membership.Status, target) {
		return errorcodes.Conflict(errorcodes.ProviderMembershipNotActive, "This provider cannot move to that state right now.")
	}
	if expected == 0 {
		expected = membership.Version
	}
	return database.WithinTx(ctx, s.opts.Pool, func(tx pgx.Tx) error {
		if err := s.opts.Providers.TransitionMembership(ctx, tx, t.OrganizationID, membership.ID, target, expected, models.HistoryEntry{
			ActorType: string(t.ActorType), ActorID: t.ActorID, ReasonCode: reasonCode,
			RequestID: t.RequestID, CorrelationID: t.CorrelationID,
		}); err != nil {
			return concurrency.AsConflict(err)
		}
		if extra != nil {
			if err := extra(tx); err != nil {
				return err
			}
		}
		entry := audit.EntryFromTenant(t, "provider.status_changed", "provider_membership", membership.ID)
		entry.PreviousValues = map[string]any{"status": membership.Status}
		entry.NewValues = map[string]any{"status": target}
		entry.Reason = reasonCode
		if err := s.opts.Audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		return s.opts.Events.Publish(ctx, tx, providerEventFor(target), "provider_membership", membership.ID,
			expected+1, t.OrganizationID, t.CorrelationID, map[string]any{
				"membershipId": membership.ID, "organizationId": t.OrganizationID,
				"previousStatus": membership.Status, "status": target, "reasonCode": reasonCode,
			})
	})
}

// SetTemporarilyUnavailable marks an ACTIVE membership TEMPORARILY_UNAVAILABLE
// with a reason and an optional end time. The provider (through their
// execution service) or the company may set it.
func (s *Service) SetTemporarilyUnavailable(ctx context.Context, t tenant.Context, membershipID, reason string, until *time.Time, expectedVersion int64) error {
	reason = strings.TrimSpace(reason)
	if reason == "" {
		return apperrors.BadRequest("A reason is required.", nil)
	}
	if until != nil && !until.After(s.opts.Now()) {
		return apperrors.BadRequest("until must be in the future.", nil)
	}
	membership, err := s.membership(ctx, t.OrganizationID, membershipID)
	if err != nil {
		return err
	}
	return s.transitionWith(ctx, t, membership, models.StatusTemporarilyUnavailable, "temporarily_unavailable", expectedVersion,
		func(tx pgx.Tx) error {
			return s.opts.Providers.SetUnavailability(ctx, tx, t.OrganizationID, membershipID, reason, until, string(t.ActorType)+":"+t.ActorID)
		})
}

// ClearTemporaryUnavailability returns a TEMPORARILY_UNAVAILABLE membership
// to ACTIVE.
func (s *Service) ClearTemporaryUnavailability(ctx context.Context, t tenant.Context, membershipID string, expectedVersion int64) error {
	membership, err := s.membership(ctx, t.OrganizationID, membershipID)
	if err != nil {
		return err
	}
	if membership.Status != models.StatusTemporarilyUnavailable {
		return errorcodes.Conflict(errorcodes.ProviderMembershipNotActive, "This provider is not marked temporarily unavailable.")
	}
	return s.transitionWith(ctx, t, membership, models.StatusActive, "availability_restored", expectedVersion,
		func(tx pgx.Tx) error {
			return s.opts.Providers.SetUnavailability(ctx, tx, t.OrganizationID, membershipID, "", nil, "")
		})
}

// Activate runs the gated activation explicitly (POST /providers/{id}/activate).
// It is idempotent: an ACTIVE membership answers with no change. A
// PENDING_SETUP membership activates only when every gate (including the
// Section 58.2 service-role and compliance gates) passes; otherwise the
// failing gates are named.
func (s *Service) Activate(ctx context.Context, t tenant.Context, membershipID string) (string, error) {
	membership, err := s.membership(ctx, t.OrganizationID, membershipID)
	if err != nil {
		return "", err
	}
	switch membership.Status {
	case models.StatusActive:
		return models.StatusActive, nil
	case models.StatusPendingSetup:
	default:
		return membership.Status, errorcodes.Conflict(errorcodes.ProviderMembershipNotActive,
			"Only a provider waiting for setup can be activated.")
	}
	gates, ready, err := s.EvaluateActivation(ctx, t.OrganizationID, membershipID)
	if err != nil {
		return "", err
	}
	if !ready {
		var failing []string
		for _, gate := range gates {
			if !gate.Passed {
				failing = append(failing, gate.Name)
			}
		}
		return membership.Status, errorcodes.Conflict(errorcodes.ProviderProvisioningIncomplete,
			"This provider cannot be activated until these requirements are met: "+strings.Join(failing, ", ")+".")
	}
	if _, err := s.TryActivate(ctx, t.OrganizationID, membershipID, t.CorrelationID); err != nil {
		return "", err
	}
	current, err := s.membership(ctx, t.OrganizationID, membershipID)
	if err != nil {
		return "", err
	}
	return current.Status, nil
}

// MembershipLifecycleResult counts one worker pass.
type MembershipLifecycleResult struct{ Expired, Restored, Removed int }

// RunMembershipLifecycle is the Section 58.2 worker: memberships whose
// invitation deadline passed become EXPIRED, temporary unavailability past
// its end time returns to ACTIVE, and ENDING memberships with no live work
// left become REMOVED.
func (s *Service) RunMembershipLifecycle(ctx context.Context, limit int) (MembershipLifecycleResult, error) {
	var result MembershipLifecycleResult
	if limit <= 0 {
		limit = 100
	}
	now := s.opts.Now()
	system := func(org string) tenant.Context {
		return tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "membership-lifecycle-worker"}
	}
	expired, err := s.opts.Providers.DueExpiredInvitations(ctx, now, limit)
	if err != nil {
		return result, err
	}
	for _, ref := range expired {
		membership, err := s.membership(ctx, ref.OrganizationID, ref.MembershipID)
		if err != nil {
			return result, err
		}
		if err := s.transitionWith(ctx, system(ref.OrganizationID), membership, models.StatusExpired, "invitation_deadline_passed", 0,
			func(tx pgx.Tx) error { return s.opts.Providers.ExpireInvitation(ctx, tx, ref.InvitationID) }); err != nil {
			return result, err
		}
		result.Expired++
	}
	due, err := s.opts.Providers.DueUnavailabilityEnds(ctx, now, limit)
	if err != nil {
		return result, err
	}
	for _, ref := range due {
		if err := s.ClearTemporaryUnavailability(ctx, system(ref.OrganizationID), ref.MembershipID, 0); err != nil {
			return result, err
		}
		result.Restored++
	}
	ending, err := s.opts.Providers.EndingMemberships(ctx, limit)
	if err != nil {
		return result, err
	}
	for _, ref := range ending {
		live, err := s.LiveWorkCount(ctx, s.opts.Pool, ref.OrganizationID, ref.MembershipID)
		if err != nil {
			return result, err
		}
		if live > 0 {
			continue
		}
		// WAL-007: an unsettled sub-wallet keeps the membership ENDING.
		if s.OffboardingBalanceBlock(ctx, ref.OrganizationID, ref.MembershipID) != nil {
			continue
		}
		if err := s.ChangeStatus(ctx, ChangeStatusInput{Tenant: system(ref.OrganizationID), MembershipID: ref.MembershipID,
			TargetStatus: models.StatusRemoved, ReasonCode: "offboarding_completed"}); err != nil {
			return result, err
		}
		result.Removed++
	}
	return result, nil
}
