// Package admincommands executes Verification's closed Secure Admin review
// dictionary (admincommand.VerificationSpec) against the native vendor case
// state machine. The Bridge only carries a validated HQ intent; this
// owner locks the case, fences on source_version, applies the transition,
// names the human reviewer in the append-only history and queues the existing
// signed Vendor callback. Nothing here writes Vendor state.
package admincommands

import (
	"context"
	"errors"
	"strings"
	"time"

	"cosmicforge/logistics/services/verification-compliance-service/internal/features/adminresources"
	"cosmicforge/logistics/services/verification-compliance-service/internal/features/organizations"
	"cosmicforge/logistics/services/verification-compliance-service/internal/features/providers"
	"cosmicforge/logistics/services/verification-compliance-service/internal/features/vendors"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/jackc/pgx/v5"
)

const SubjectKind = "vendor-cases"

// OrganizationSubjectKind is a company submission from fleet-partner-service.
const OrganizationSubjectKind = "organization-submissions"

// ProviderSubjectKind is a provider or vehicle case from dispatch, taxi or hauling.
const ProviderSubjectKind = "provider-cases"

type Executor struct{}

func Spec() admincommand.Spec { return admincommand.VerificationSpec() }

func (Executor) Current(ctx context.Context, tx pgx.Tx, kind, id string) (int64, string, error) {
	item, err := adminresources.Source().Read(ctx, tx, kind, id, false)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, "", admincommand.ErrNotFound
	}
	if err != nil {
		return 0, "", err
	}
	if item.SourceVersion == nil || item.Status == nil {
		return 0, "", admincommand.ErrNotFound
	}
	return *item.SourceVersion, strings.ToUpper(*item.Status), nil
}

// Decision maps one dictionary action onto a native decision input.
func Decision(in admincommand.Execution) (vendors.DecisionInput, error) {
	d := vendors.DecisionInput{CaseRef: in.SubjectID, ExpectedVersion: in.ExpectedVersion, DecidedBy: in.Staff, DecidedByKind: vendors.DecidedByStaff, OperationRef: in.OperationID, Now: in.Now.UTC()}
	switch in.Action {
	case "START_REVIEW":
		d.Status = vendors.StatusInProgress
	case "REQUEST_REMEDIATION":
		d.Status, d.ReasonCode, d.Remediation = vendors.StatusPendingReview, in.ReasonCode, in.Params["remediation"]
	case "APPROVE_CASE":
		on, err := time.Parse("2006-01-02", in.Params["expires_on"])
		if err != nil {
			return d, admincommand.ErrRejected
		}
		expires := on.UTC()
		d.Status, d.ExpiresAt = vendors.StatusVerified, &expires
	case "REJECT_CASE":
		d.Status, d.ReasonCode = vendors.StatusRejected, in.Params["reason"]
	case "SUSPEND_CASE":
		d.Status, d.ReasonCode = vendors.StatusSuspended, in.Params["reason"]
	case "REOPEN_CASE":
		d.Status, d.AppealRef = vendors.StatusPendingReview, in.Params["appeal_ref"]
	default:
		return d, admincommand.ErrRejected
	}
	return d, nil
}

// Apply runs one Bridge-originated decision. Centralized Admin (HQ) has
// authorized the staff permission and scope, so no native operator
// grant is re-checked here. The subject-kind and action lists still close the
// dictionary, and every family's own state machine, version fence and
// callback outbox decide what actually happens.
func (Executor) Apply(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	if in.SubjectKind != SubjectKind && in.SubjectKind != OrganizationSubjectKind && in.SubjectKind != ProviderSubjectKind {
		return out, admincommand.ErrNotFound
	}
	// Resolve the subject from the owner's case index, never caller parameters.
	// Use the same transaction as the version-fenced native transition.
	var conflict bool
	err := tx.QueryRow(ctx, `SELECT lower($3::text) IN
		(lower(coalesce(subject_id::text,'')), lower(coalesce(organization_id::text,'')))
		OR EXISTS (SELECT 1 FROM vendor_verification_cases v
			WHERE $1='vendor-cases' AND v.id::text=$2 AND lower(v.business_id::text)=lower($3::text))
		FROM verification_case_index WHERE case_kind=$1 AND id::text=$2`,
		in.SubjectKind, in.SubjectID, in.Staff).Scan(&conflict)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, admincommand.ErrNotFound
	}
	if err != nil {
		return out, err
	}
	if conflict || strings.TrimSpace(in.Staff) == "" {
		return out, adminpolicy.ErrDenied
	}
	if in.SubjectKind == ProviderSubjectKind {
		return applyProvider(ctx, tx, in)
	}
	in = Generic(in)
	if in.SubjectKind == OrganizationSubjectKind {
		return applyOrganization(ctx, tx, in)
	}
	decision, err := Decision(in)
	if err != nil {
		return out, err
	}
	result, err := vendors.ApplyDecision(ctx, tx, decision)
	switch {
	case errors.Is(err, vendors.ErrCaseNotFound):
		return out, admincommand.ErrNotFound
	case errors.Is(err, vendors.ErrVersionConflict):
		return out, admincommand.ErrConflict
	case errors.Is(err, vendors.ErrIllegalTransition), errors.Is(err, vendors.ErrReasonRequired), errors.Is(err, vendors.ErrInvalidReason),
		errors.Is(err, vendors.ErrFutureExpiryRequired), errors.Is(err, vendors.ErrAppealRequired), errors.Is(err, vendors.ErrAppealNotApplicable), errors.Is(err, vendors.ErrAppealReused):
		return out, admincommand.ErrRejected
	case err != nil:
		return out, err
	}
	return admincommand.Transition{PriorVersion: result.Prior.SourceVersion, PriorState: result.Prior.Status, ResultingState: result.Current.Status, Outcome: "APPLIED_BY_VERIFICATION_OWNER"}, nil
}

var _ admincommand.Executor = Executor{}

// OrganizationDecision maps one organization action onto a decision.
func OrganizationDecision(in admincommand.Execution) (status string, restriction string, issues []map[string]any, err error) {
	restriction = "NONE"
	switch in.Action {
	case "START_ORGANIZATION_REVIEW":
		status = organizations.StatusInProgress
	case "REQUEST_ORGANIZATION_CHANGES":
		status = organizations.StatusChangesRequired
		issue := map[string]any{"code": in.Params["issue"], "remediation": in.Params["remediation"]}
		if document := in.Params["document"]; document != "" {
			issue["documentReference"] = document
		}
		issues = []map[string]any{issue}
	case "APPROVE_ORGANIZATION":
		status = organizations.StatusVerified
	case "REJECT_ORGANIZATION":
		status = organizations.StatusRejected
		issues = []map[string]any{{"code": in.Params["reason"], "remediation": "REJECTED"}}
	case "SUSPEND_ORGANIZATION":
		status, restriction = organizations.StatusSuspended, "SUSPENDED"
		issues = []map[string]any{{"code": in.Params["reason"], "remediation": "SUSPENDED"}}
	default:
		err = admincommand.ErrRejected
	}
	return
}

// applyOrganization decides a company submission. The decision is fenced on
// the submission's source version and queued for delivery to Fleet in the
// same transaction.
func applyOrganization(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	status, restriction, issues, err := OrganizationDecision(in)
	if err != nil {
		return out, err
	}
	var organizationID, submissionID, prior string
	var priorVersion int64
	err = tx.QueryRow(ctx, `SELECT organization_id, submission_id, status, source_version
		FROM organization_verification_submissions WHERE id::text=$1 FOR UPDATE`, in.SubjectID).
		Scan(&organizationID, &submissionID, &prior, &priorVersion)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, admincommand.ErrNotFound
	}
	if err != nil {
		return out, err
	}
	if priorVersion != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	result, err := organizations.ApplyDecision(ctx, tx, organizations.DecisionInput{
		OrganizationID: organizationID, SubmissionID: submissionID, Status: status,
		RestrictionStatus: restriction, ExpectedVersion: in.ExpectedVersion, Issues: issues,
		DecidedBy: "staff:" + in.Staff,
	})
	switch {
	case errors.Is(err, organizations.ErrSubmissionNotFound):
		return out, admincommand.ErrConflict
	case errors.Is(err, organizations.ErrInvalidDecision):
		return out, admincommand.ErrRejected
	case err != nil:
		return out, err
	}
	return admincommand.Transition{PriorVersion: priorVersion, PriorState: prior, ResultingState: result.Status, Outcome: "APPLIED_BY_VERIFICATION_OWNER"}, nil
}

// Generic maps the subject-independent decisions (APPROVE, REJECT,
// REQUEST_MORE_INFO, SUSPEND) onto each existing family's own transition, so
// HQ uses one vocabulary while every family keeps its own state machine.
func Generic(in admincommand.Execution) admincommand.Execution {
	params := map[string]string{}
	for k, v := range in.Params {
		params[k] = v
	}
	remediation := params["remediation"]
	if remediation == "" {
		remediation = "PROVIDE_ADDITIONAL_DOCUMENT"
	}
	switch in.SubjectKind {
	case SubjectKind:
		switch in.Action {
		case "APPROVE":
			in.Action = "APPROVE_CASE"
		case "REJECT":
			in.Action = "REJECT_CASE"
		case "SUSPEND":
			in.Action = "SUSPEND_CASE"
		case "REQUEST_MORE_INFO":
			in.Action, in.ReasonCode = "REQUEST_REMEDIATION", params["reason"]
			params["remediation"] = remediation
		}
	case OrganizationSubjectKind:
		switch in.Action {
		case "APPROVE":
			in.Action = "APPROVE_ORGANIZATION"
		case "REJECT":
			in.Action = "REJECT_ORGANIZATION"
		case "SUSPEND":
			in.Action = "SUSPEND_ORGANIZATION"
		case "REQUEST_MORE_INFO":
			in.Action = "REQUEST_ORGANIZATION_CHANGES"
			params["issue"], params["remediation"] = params["reason"], remediation
		}
	}
	in.Params = params
	return in
}

// applyProvider decides a provider or vehicle case. The decision is fenced on
// the case version and queued for signed delivery to the source service in
// the same transaction.
func applyProvider(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	switch in.Action {
	case "APPROVE", "REJECT", "REQUEST_MORE_INFO", "SUSPEND":
	default:
		return out, admincommand.ErrRejected
	}
	result, err := providers.ApplyDecision(ctx, tx, providers.DecisionInput{CaseID: in.SubjectID, Decision: in.Action, ReasonCode: in.Params["reason"],
		ExpectedVersion: in.ExpectedVersion, DecidedBy: "staff:" + in.Staff, OperationRef: in.OperationID, Now: in.Now.UTC()})
	switch {
	case errors.Is(err, providers.ErrCaseNotFound):
		return out, admincommand.ErrNotFound
	case errors.Is(err, providers.ErrVersionConflict):
		return out, admincommand.ErrConflict
	case errors.Is(err, providers.ErrIllegalTransition), errors.Is(err, providers.ErrReasonRequired):
		return out, admincommand.ErrRejected
	case err != nil:
		return out, err
	}
	return admincommand.Transition{PriorVersion: result.Prior.SourceVersion, PriorState: result.Prior.Status, ResultingState: result.Current.Status, Outcome: "APPLIED_BY_VERIFICATION_OWNER"}, nil
}
