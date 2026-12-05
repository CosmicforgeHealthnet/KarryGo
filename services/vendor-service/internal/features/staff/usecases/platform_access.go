package staffusecases

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/vendor-service/internal/events"
	staffmodels "cosmicforge/logistics/services/vendor-service/internal/features/staff/models"
)

// ErrPlatformAccessTransition refuses a platform access change the staff state
// machine does not allow: suspending a member already suspended by the
// platform, or reinstating one who is active or whom the vendor suspended.
var ErrPlatformAccessTransition = errors.New("staff: platform access transition not allowed")

// ErrPlatformAccessVersion means the staff record moved on since it was read.
var ErrPlatformAccessVersion = errors.New("staff: platform access version conflict")

// PlatformAccessInput is a Centralized Admin (HQ) safety action on one vendor
// staff member, executed by the admin bridge inside the owner command's
// transaction. HQ authorized it (permission, scope and approval); the vendor
// business's own IAM, which governs its staff, is not consulted.
type PlatformAccessInput struct {
	StaffID         string
	VendorID        string
	Suspend         bool
	ReasonCode      string
	ActorRef        string // HQ staff id executing the command
	ApproverRef     string // HQ approver
	OperationID     string
	ExpectedVersion int64
}

// PlatformAccessTx applies a platform suspension or reinstatement through the
// staff state machine (active <-> suspended) in tx:
//
//   - suspend: active -> suspended (source PLATFORM). A member the vendor
//     already suspended is escalated to a PLATFORM suspension, so the vendor
//     cannot lift it. Every live session is revoked, as on any suspension.
//   - reinstate: only a PLATFORM suspension returns to active. A vendor's own
//     suspension stays the vendor's decision. Revoked sessions stay revoked.
//
// It writes the audit row and the staff outbox event in the same transaction
// and returns the prior version and the prior and resulting states.
func PlatformAccessTx(ctx context.Context, tx pgx.Tx, in PlatformAccessInput) (int64, string, string, error) {
	var status, source string
	var version int64
	err := tx.QueryRow(ctx, `SELECT status, COALESCE(suspension_source, ''), version FROM vendor_staff WHERE id = $1 AND vendor_id = $2 FOR UPDATE`, in.StaffID, in.VendorID).Scan(&status, &source, &version)
	if err != nil {
		return 0, "", "", err
	}
	if version != in.ExpectedVersion {
		return 0, "", "", ErrPlatformAccessVersion
	}
	prior := PlatformAccessState(status, source)
	var next, action, event string
	switch {
	case in.Suspend && (status == staffmodels.StaffStatusActive || source == staffmodels.SuspensionByVendor):
		next, action, event = "SUSPENDED_BY_PLATFORM", "staff.platform_suspended", "vendor.staff.suspended"
		if _, err = tx.Exec(ctx, `UPDATE vendor_staff SET status = 'suspended', suspension_source = 'PLATFORM',
				suspended_at = COALESCE(suspended_at, now()), suspended_reason = $3, updated_at = now(), version = version + 1
			WHERE id = $1 AND vendor_id = $2 AND version = $4`, in.StaffID, in.VendorID, "platform:"+in.ReasonCode, version); err != nil {
			return 0, "", "", err
		}
		if _, err = tx.Exec(ctx, `UPDATE vendor_sessions SET revoked_at = now(), revoked_reason = 'staff_platform_suspended' WHERE staff_id = $1 AND revoked_at IS NULL`, in.StaffID); err != nil {
			return 0, "", "", err
		}
	case !in.Suspend && status == staffmodels.StaffStatusSuspended && source == staffmodels.SuspensionByPlatform:
		next, action, event = "ACTIVE", "staff.platform_reinstated", "vendor.staff.reactivated"
		if _, err = tx.Exec(ctx, `UPDATE vendor_staff SET status = 'active', suspension_source = NULL, suspended_at = NULL,
				suspended_reason = NULL, updated_at = now(), version = version + 1
			WHERE id = $1 AND vendor_id = $2 AND version = $3`, in.StaffID, in.VendorID, version); err != nil {
			return 0, "", "", err
		}
	default:
		return 0, "", "", ErrPlatformAccessTransition
	}
	before, _ := json.Marshal(map[string]any{"status": status, "suspension_source": source, "version": version})
	after, _ := json.Marshal(map[string]any{"state": next, "version": version + 1, "approver_ref": in.ApproverRef, "operation_id": in.OperationID})
	if _, err = tx.Exec(ctx, `INSERT INTO vendor_audit_log (id, vendor_id, actor_type, actor_id, action, aggregate_type, aggregate_id, correlation_id, before_data, after_data, reason)
		VALUES ($1, $2, 'hq_staff', $3, $4, 'vendor_staff', $5, NULLIF($6, ''), $7, $8, $9)`,
		"val_"+uuid.NewString(), in.VendorID, in.ActorRef, action, in.StaffID, in.OperationID, before, after, in.ReasonCode); err != nil {
		return 0, "", "", err
	}
	payload := map[string]any{"staff_id": in.StaffID, "vendor_id": in.VendorID, "source": "PLATFORM", "reason": in.ReasonCode}
	correlation := in.OperationID
	if correlation == "" {
		correlation = uuid.NewString()
	}
	if err = events.NewDomainPublisher(events.NewOutboxRepository(nil)).Publish(ctx, tx, event, "vendor_staff", in.StaffID, version+1, in.VendorID, correlation, "", payload); err != nil {
		return 0, "", "", err
	}
	return version, prior, next, nil
}

// PlatformAccessState is the access state HQ sees for a staff member.
func PlatformAccessState(status, source string) string {
	if status != staffmodels.StaffStatusSuspended {
		return "ACTIVE"
	}
	if source == staffmodels.SuspensionByPlatform {
		return "SUSPENDED_BY_PLATFORM"
	}
	return "SUSPENDED_BY_VENDOR"
}
