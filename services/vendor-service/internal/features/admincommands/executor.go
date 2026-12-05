package admincommands

import (
	"context"
	"cosmicforge/logistics/services/vendor-service/internal/features/adminresources"
	"cosmicforge/logistics/services/vendor-service/internal/features/food"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
	"cosmicforge/logistics/services/vendor-service/internal/features/production"
	"cosmicforge/logistics/services/vendor-service/internal/features/shop"
	staffusecases "cosmicforge/logistics/services/vendor-service/internal/features/staff/usecases"
	"cosmicforge/logistics/services/vendor-service/internal/features/vendors"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/apperrors"
	"errors"
	"github.com/jackc/pgx/v5"
	"strconv"
	"time"
)

const Owner = "vendor-service"

type Executor struct {
	Vendor     *vendors.Service
	Food       *food.Service
	Shop       *shop.Service
	Production *production.Service
	Orders     *orders.Service
}

func Spec() admincommand.Spec { return admincommand.VendorSpec() }
func (e Executor) AuthorizeStaff(ctx context.Context, tx pgx.Tx, staff, kind, id string) error {
	return adminresources.Source().AuthorizeStaff(ctx, tx, staff, kind, id)
}
func (e Executor) Current(ctx context.Context, tx pgx.Tx, kind, id string) (int64, string, error) {
	item, err := adminresources.Source().Read(ctx, tx, kind, id, false)
	if err != nil {
		return 0, "", err
	}
	version := int64(0)
	state := "UNKNOWN"
	if item.SourceVersion != nil {
		version = *item.SourceVersion
	}
	if item.Status != nil {
		state = *item.Status
	}
	return version, state, nil
}

// Apply runs one Bridge-originated command. Centralized Admin (HQ) has
// authorized it (permission, scope and, where required, approval), so Vendor's
// native staff IAM, which governs a vendor business's own staff, is not
// consulted for HQ staff. The action and case-kind lists close the dictionary:
// an action or subject kind outside it is refused.
func (e Executor) Apply(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	business, branch, _, err := adminresources.NativeTarget(ctx, tx, in.SubjectKind, in.SubjectID)
	if err != nil {
		return out, err
	}
	if in.Spec.VersionOf == admincommand.VersionCase {
		caseKinds := map[string]bool{"merchants": true, "branches": true, "food-items": true, "shop-listings": true, "stock-balances": true, "production-jobs": true, "production-exceptions": true, "capacity-reservations": true, "vendor-orders": true}
		if !caseKinds[in.SubjectKind] {
			return out, admincommand.ErrRejected
		}
		return applyCase(ctx, tx, in, business, branch)
	}
	currentVersion, _, err := e.Current(ctx, tx, in.SubjectKind, in.SubjectID)
	if err != nil {
		return out, err
	}
	if currentVersion != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	switch in.Action {
	case "PROCESS_APPROVED_SUBSTITUTION", "PAUSE_MERCHANT", "REOPEN_MERCHANT", "PAUSE_BRANCH", "REOPEN_BRANCH", "BLOCK_PRODUCTION", "RESUME_PRODUCTION", "REPORT_PRODUCTION_DELAY", "RESCHEDULE_CAPACITY", "TAKE_DOWN_LISTING", "RESTORE_LISTING", "SUSPEND_VENDOR_STAFF_ACCESS", "REINSTATE_VENDOR_STAFF_ACCESS":
	default:
		return out, admincommand.ErrRejected
	}
	var version int64
	var prior, next string
	switch in.Action {
	case "PROCESS_APPROVED_SUBSTITUTION":
		if e.Orders == nil {
			return out, admincommand.ErrDisabled
		}
		version, next, err = e.Orders.ProcessApprovedSubstitutionInTx(ctx, tx, orders.Actor{StaffID: in.Staff, VendorID: business}, orders.Scope{BranchIDs: []string{branch}}, in.SubjectID, in.ExpectedVersion)
		prior = "APPROVED"

	case "SUSPEND_VENDOR_STAFF_ACCESS", "REINSTATE_VENDOR_STAFF_ACCESS":
		// A platform safety action on one staff member, through Vendor's own
		// staff state machine. HQ authorized it; the business's IAM is not
		// consulted, and the business cannot lift a platform suspension.
		approver := ""
		if in.Approval != nil {
			approver = in.Approval.ApproverRef
		}
		version, prior, next, err = staffusecases.PlatformAccessTx(ctx, tx, staffusecases.PlatformAccessInput{StaffID: in.SubjectID, VendorID: business, Suspend: in.Action == "SUSPEND_VENDOR_STAFF_ACCESS", ReasonCode: platformReason(in), ActorRef: in.Staff, ApproverRef: approver, OperationID: in.OperationID, ExpectedVersion: in.ExpectedVersion})
		if errors.Is(err, staffusecases.ErrPlatformAccessVersion) {
			return out, admincommand.ErrConflict
		}
		if errors.Is(err, staffusecases.ErrPlatformAccessTransition) {
			return out, admincommand.ErrRejected
		}
	case "PAUSE_MERCHANT", "REOPEN_MERCHANT", "PAUSE_BRANCH", "REOPEN_BRANCH":
		if e.Vendor == nil {
			return out, admincommand.ErrDisabled
		}
		version, prior, next, err = e.Vendor.AdministrativeOperationalStatusTx(ctx, tx, vendors.Actor{StaffID: in.Staff, VendorID: business, CorrelationID: in.OperationID}, branch, in.Action == "REOPEN_MERCHANT" || in.Action == "REOPEN_BRANCH", in.ExpectedVersion)
	case "BLOCK_PRODUCTION", "RESUME_PRODUCTION", "REPORT_PRODUCTION_DELAY", "RESCHEDULE_CAPACITY":
		if e.Production == nil {
			return out, admincommand.ErrDisabled
		}
		actor := production.Actor{StaffID: in.Staff, VendorID: business, CommandRef: in.IdempotencyKey, CorrelationID: in.OperationID}
		scope := production.Scope{BranchIDs: []string{branch}}
		if in.Action == "RESCHEDULE_CAPACITY" {
			start, a := strconv.ParseInt(in.Params["window_start_unix"], 10, 64)
			end, b := strconv.ParseInt(in.Params["window_end_unix"], 10, 64)
			if a != nil || b != nil || start <= 0 || end <= start {
				return out, admincommand.ErrRejected
			}
			_, prior, err = e.Current(ctx, tx, in.SubjectKind, in.SubjectID)
			if err != nil {
				return out, err
			}
			_, _, err = e.Production.RescheduleInTx(ctx, tx, actor, scope, in.SubjectID, production.RescheduleInput{ExpectedVersion: in.ExpectedVersion, WindowStart: time.Unix(start, 0).UTC(), WindowEnd: time.Unix(end, 0).UTC()})
			version, next = in.ExpectedVersion, prior
		} else if in.Action == "REPORT_PRODUCTION_DELAY" {
			_, prior, err = e.Current(ctx, tx, in.SubjectKind, in.SubjectID)
			if err != nil {
				return out, err
			}
			if prior != "PLANNED" && prior != "QUEUED" && prior != "IN_PROGRESS" && prior != "BLOCKED" {
				return out, admincommand.ErrRejected
			}
			start, parseStart := strconv.ParseInt(in.Params["window_start_unix"], 10, 64)
			end, parseEnd := strconv.ParseInt(in.Params["window_end_unix"], 10, 64)
			if parseStart != nil || parseEnd != nil || start <= 0 || end <= start {
				return out, admincommand.ErrRejected
			}
			from, to := time.Unix(start, 0).UTC(), time.Unix(end, 0).UTC()
			err = e.Production.ReportDelayInTx(ctx, tx, actor, in.SubjectID, production.DelayInput{ExpectedVersion: in.ExpectedVersion, ReasonCode: in.Params["reason"], NewWindowStart: &from, NewWindowEnd: &to, IdempotencyKey: in.IdempotencyKey})
			version, next = in.ExpectedVersion, prior
		} else {
			version, prior, next, err = e.Production.AdministrativeInterruptionTx(ctx, tx, actor, scope, in.SubjectID, in.Action == "RESUME_PRODUCTION", in.ReasonCode, in.ExpectedVersion)
		}
	case "TAKE_DOWN_LISTING", "RESTORE_LISTING":
		if in.SubjectKind == "food-items" {
			if e.Food == nil {
				return out, admincommand.ErrDisabled
			}
			version, prior, next, err = e.Food.AdministrativeListingTx(ctx, tx, food.Actor{StaffID: in.Staff, VendorID: business, CommandRef: in.IdempotencyKey, CorrelationID: in.OperationID}, food.Scope{BranchIDs: []string{branch}}, in.SubjectID, in.Action == "RESTORE_LISTING", in.ExpectedVersion)
		} else {
			if e.Shop == nil {
				return out, admincommand.ErrDisabled
			}
			version, prior, next, err = e.Shop.AdministrativeListingTx(ctx, tx, shop.Actor{StaffID: in.Staff, VendorID: business, CommandRef: in.IdempotencyKey, CorrelationID: in.OperationID}, shop.Scope{BranchIDs: []string{branch}}, in.SubjectID, in.Action == "RESTORE_LISTING", in.ExpectedVersion)
		}
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return out, admincommand.ErrNotFound
	}
	if errors.Is(err, orders.ErrVersionConflict) {
		return out, admincommand.ErrConflict
	}
	if errors.Is(err, orders.ErrOrderConflict) || errors.Is(err, orders.ErrForbidden) {
		return out, admincommand.ErrRejected
	}
	if errors.Is(err, orders.ErrOrderNotFound) {
		return out, admincommand.ErrNotFound
	}
	if errors.Is(err, orders.ErrDependencyMissing) || errors.Is(err, orders.ErrDisabled) {
		return out, admincommand.ErrDisabled
	}
	if err != nil {
		var app *apperrors.Error
		if errors.As(err, &app) && app.Status >= 400 && app.Status < 500 {
			if app.Status == 409 {
				return out, admincommand.ErrConflict
			}
			return out, admincommand.ErrRejected
		}
		return out, err
	}
	actualVersion, actualState, readErr := e.Current(ctx, tx, in.SubjectKind, in.SubjectID)
	if readErr != nil {
		return out, readErr
	}
	if actualVersion != version+1 || actualState != next {
		return out, admincommand.ErrConflict
	}
	outcome := "APPLIED_BY_OWNER"
	if in.Action == "PROCESS_APPROVED_SUBSTITUTION" {
		outcome = "APPROVED_SUBSTITUTION_INVENTORY_RECONCILED"
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: next, Outcome: outcome}, nil
}

// platformReason is the suspension reason parameter, or the command's own
// reason code for a reinstatement.
func platformReason(in admincommand.Execution) string {
	if reason := in.Params["reason"]; reason != "" {
		return reason
	}
	return in.ReasonCode
}

var _ adminowner.StaffAuthorizer = Executor{}
