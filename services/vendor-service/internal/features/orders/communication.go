package orders

// Customer-vendor chat. A VendorOrder's status decides whether its chat is
// open; this file turns status moves into communication-service events
// (shared/go/commcontract), appended in the same transaction as the move so
// a chat opens or closes exactly when the order change commits.

import (
	"context"
	"strings"

	"github.com/jackc/pgx/v5"

	vendorevents "cosmicforge/logistics/services/vendor-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

// ChatPhase is where a VendorOrder is in its chat's life.
type ChatPhase int

const (
	// ChatNotYet: before the vendor accepted. Nobody can chat.
	ChatNotYet ChatPhase = iota
	// ChatOpen: accepted and still being worked on.
	ChatOpen
	// ChatClosed: delivered, completed, cancelled, rejected or refunded.
	ChatClosed
)

// ChatPhaseOf maps a status to its chat phase. A status this function does not
// know is treated as closed, so a new status can never leave a chat open by
// accident.
func ChatPhaseOf(s VendorStatus) ChatPhase {
	switch s {
	case VendorStatusCreated, VendorStatusPendingPayment, VendorStatusPaid, VendorStatusSentToVendor:
		return ChatNotYet
	case VendorStatusAccepted, VendorStatusPreparing, VendorStatusPicking, VendorStatusSubstitutionReq, VendorStatusAwaitingCustomer,
		VendorStatusPacking, VendorStatusReady, VendorStatusReadyForPickup, VendorStatusHandedOver, VendorStatusPickedUp, VendorStatusDelivering:
		return ChatOpen
	}
	return ChatClosed
}

// chatCloseReason is the contract reason for a closing status.
func chatCloseReason(s VendorStatus) string {
	if s == VendorStatusDelivered || s == VendorStatusCompleted {
		return commcontract.CloseCompleted
	}
	return commcontract.CloseCancelled
}

// customerChatName is how a vendor sees a customer until customer-service
// supplies the customer's own name. Vendor Service never holds it.
const customerChatName = "Customer"

// appendChatEvents records the chat consequence of moving a VendorOrder from
// one status to another. It must run in the transaction that moved it, after
// the version bump, so the event carries the new version.
func appendChatEvents(ctx context.Context, tx pgx.Tx, outbox *vendorevents.DomainPublisher, vendorOrderID string, from, to VendorStatus) error {
	if outbox == nil {
		return nil
	}
	before, after := ChatPhaseOf(from), ChatPhaseOf(to)
	if before == after || (before == ChatNotYet && after == ChatClosed) {
		// No change, or an order that ended before it was accepted: it never
		// had a chat.
		return nil
	}
	if before == ChatClosed {
		return nil
	}
	var version int64
	var customerID, businessID, branchID, branchName, brandName string
	if err := tx.QueryRow(ctx, `
		SELECT v.version, v.customer_id, v.business_id, v.branch_id, COALESCE(b.display_name, ''), COALESCE(br.display_name, '')
		  FROM commerce_vendor_orders v
		  LEFT JOIN vendor_branches b ON b.id = v.branch_id AND b.business_id = v.business_id
		  LEFT JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = v.business_id
		 WHERE v.id = $1`, vendorOrderID).Scan(&version, &customerID, &businessID, &branchID, &branchName, &brandName); err != nil {
		return err
	}
	if after == ChatClosed {
		return outbox.Publish(ctx, tx, commcontract.EventThreadClosed, "VendorOrder", vendorOrderID, version, businessID, vendorOrderID, "",
			commcontract.ThreadClosed{Kind: commcontract.KindCustomerVendor, SourceRef: vendorOrderID, Reason: chatCloseReason(to)})
	}
	return outbox.Publish(ctx, tx, commcontract.EventThreadOpened, "VendorOrder", vendorOrderID, version, businessID, vendorOrderID, "",
		commcontract.ThreadOpened{
			Kind: commcontract.KindCustomerVendor, SourceRef: vendorOrderID, Title: chatTitle(vendorOrderID),
			Participants: []commcontract.Participant{
				{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: customerID, DisplayName: customerChatName},
				{Slot: commcontract.SlotVendor, ActorType: commcontract.ActorVendorBranch, ActorID: branchID, DisplayName: BranchChatName(brandName, branchName)},
			},
		})
}

// BranchChatName is what a customer sees for a branch: "Brand - Branch", or
// whichever part is usable. A name the chat contract would refuse (too long,
// or looking like a phone number) falls back rather than blocking the chat.
func BranchChatName(brand, branch string) string {
	brand, branch = strings.TrimSpace(brand), strings.TrimSpace(branch)
	candidates := []string{}
	// A branch often already starts with its brand ("Mama Put - Lekki"):
	// the brand is not said twice.
	if brand != "" && branch != "" && !strings.EqualFold(brand, branch) &&
		!strings.HasPrefix(strings.ToLower(branch), strings.ToLower(brand)) {
		candidates = append(candidates, brand+" - "+branch)
	}
	candidates = append(candidates, branch, brand)
	for _, c := range candidates {
		if c == "" {
			continue
		}
		if name, err := commcontract.CleanDisplayName(c); err == nil {
			return name
		}
		if r := []rune(c); len(r) > 64 {
			if name, err := commcontract.CleanDisplayName(string(r[:64])); err == nil {
				return name
			}
		}
	}
	return "Vendor"
}

// chatTitle is a short, human order reference for the chat header.
func chatTitle(vendorOrderID string) string {
	ref := vendorOrderID
	if i := strings.LastIndexAny(ref, "_-"); i >= 0 && i+1 < len(ref) {
		ref = ref[i+1:]
	}
	if len(ref) > 6 {
		ref = ref[len(ref)-6:]
	}
	return "Order #" + strings.ToUpper(ref)
}
