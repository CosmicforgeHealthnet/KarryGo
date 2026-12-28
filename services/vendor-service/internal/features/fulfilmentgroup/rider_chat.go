package fulfilmentgroup

// Rider chat for vendor-run deliveries. When a branch's own rider is
// assigned, two conversations open: the branch with its rider, and the
// customer with the rider (separate, so the rider never sees the customer's
// chat with the vendor). Replacing the rider moves both to the new rider at
// once; the delivery ending closes both. Events are appended in the
// transaction that moved the mission.

import (
	"context"
	"strings"

	"github.com/jackc/pgx/v5"

	vendorevents "cosmicforge/logistics/services/vendor-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

// riderChatState is what decides a delivery's rider chats.
type riderChatState struct {
	Status  VendorMissionStatus
	StaffID string
}

// riderChatOpen reports whether a mission in this state has live rider chats:
// a rider is assigned and the delivery has not ended.
func riderChatOpen(s riderChatState) bool {
	if strings.TrimSpace(s.StaffID) == "" {
		return false
	}
	switch s.Status {
	case VendorMissionAssigned, VendorMissionReadyForPickup, VendorMissionCustodyTransferred,
		VendorMissionOutForDelivery, VendorMissionReturnRequired:
		return true
	}
	// PLANNED has no rider yet; DELIVERED, RETURNED and FAILED are over, and
	// a status this code does not know counts as over.
	return false
}

// riderChatAction is what a mission move means for its rider chats.
type riderChatAction int

const (
	riderChatNone riderChatAction = iota
	riderChatOpenBoth
	riderChatSwapRider
	// riderChatRemoveRider: the rider was taken off a delivery that is still
	// on. They lose the chats at once; the chats stay open for the next rider.
	riderChatRemoveRider
	riderChatCloseBoth
)

// riderChatOngoing reports whether a delivery is still on, rider or not.
func riderChatOngoing(s VendorMissionStatus) bool {
	return s == VendorMissionPlanned || riderChatOpen(riderChatState{Status: s, StaffID: "x"})
}

func decideRiderChat(before, after riderChatState) riderChatAction {
	was, is := riderChatOpen(before), riderChatOpen(after)
	switch {
	case !was && is:
		return riderChatOpenBoth
	case was && !is && strings.TrimSpace(after.StaffID) == "" && riderChatOngoing(after.Status):
		return riderChatRemoveRider
	case was && !is:
		return riderChatCloseBoth
	case was && is && before.StaffID != after.StaffID:
		return riderChatSwapRider
	}
	return riderChatNone
}

func riderChatCloseReason(s VendorMissionStatus) string {
	if s == VendorMissionDelivered {
		return commcontract.CloseCompleted
	}
	return commcontract.CloseCancelled
}

// appendRiderChatEvents records the rider-chat consequence of a mission move.
// Call it after the mission row was updated, in the same transaction.
func appendRiderChatEvents(ctx context.Context, tx pgx.Tx, outbox *vendorevents.DomainPublisher, missionID string, before riderChatState) error {
	if outbox == nil {
		return nil
	}
	var after riderChatState
	var version int64
	var businessID, branchID, customerID, branchName, brandName, riderName string
	if err := tx.QueryRow(ctx, `
		SELECT m.status, COALESCE(m.assigned_staff_id, ''), m.version, m.business_id, m.branch_id, g.customer_id,
		       COALESCE(b.display_name, ''), COALESCE(br.display_name, ''), COALESCE(rs.display_name, '')
		  FROM commerce_vendor_missions m
		  JOIN commerce_fulfilment_groups g ON g.id = m.group_id
		  LEFT JOIN vendor_branches b ON b.id = m.branch_id AND b.business_id = m.business_id
		  LEFT JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = m.business_id
		  LEFT JOIN vendor_staff rs ON rs.id = m.assigned_staff_id AND rs.vendor_id = m.business_id
		 WHERE m.id = $1`, missionID).Scan(&after.Status, &after.StaffID, &version, &businessID, &branchID, &customerID, &branchName, &brandName, &riderName); err != nil {
		return err
	}
	action := decideRiderChat(before, after)
	if action == riderChatNone {
		return nil
	}
	kinds := []string{commcontract.KindVendorRider, commcontract.KindCustomerRider}
	publish := func(eventType, kind string, payload any) error {
		return outbox.Publish(ctx, tx, eventType, "VendorMission", missionID+":"+kind, version, businessID, missionID, "", payload)
	}
	rider := commcontract.Participant{
		Slot: commcontract.SlotRider, ActorType: commcontract.ActorVendorRider, ActorID: after.StaffID,
		DisplayName: riderPersonName(riderName, brandName, branchName),
	}
	for _, kind := range kinds {
		var err error
		switch action {
		case riderChatOpenBoth:
			other := commcontract.Participant{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: customerID, DisplayName: "Customer"}
			if kind == commcontract.KindVendorRider {
				other = commcontract.Participant{Slot: commcontract.SlotVendor, ActorType: commcontract.ActorVendorBranch, ActorID: branchID,
					DisplayName: branchDisplayName(brandName, branchName)}
			}
			err = publish(commcontract.EventThreadOpened, kind, commcontract.ThreadOpened{
				Kind: kind, SourceRef: missionID, Title: deliveryTitle(missionID), Participants: []commcontract.Participant{other, rider},
			})
		case riderChatSwapRider:
			err = publish(commcontract.EventParticipantSet, kind, commcontract.ParticipantSet{Kind: kind, SourceRef: missionID, Participant: rider})
		case riderChatRemoveRider:
			err = publish(commcontract.EventParticipantRemoved, kind, commcontract.ParticipantRemoved{Kind: kind, SourceRef: missionID, Slot: commcontract.SlotRider})
		case riderChatCloseBoth:
			err = publish(commcontract.EventThreadClosed, kind, commcontract.ThreadClosed{Kind: kind, SourceRef: missionID, Reason: riderChatCloseReason(after.Status)})
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// riderPersonName is the rider by first name when the business gave one
// ("Tunde from Mama Put"), otherwise the business's rider ("Mama Put rider").
func riderPersonName(person, brand, branch string) string {
	first := strings.Fields(person)
	base := strings.TrimSpace(brand)
	if base == "" {
		base = strings.TrimSpace(branch)
	}
	if len(first) > 0 {
		label := first[0]
		if base != "" {
			label += " from " + base
		}
		if name, err := commcontract.CleanDisplayName(label); err == nil {
			return name
		}
	}
	return riderChatName(brand, branch)
}

// riderChatName is how a vendor's own rider appears. Vendor staff records hold
// no names (only sign-in contacts, never shown), so the rider is named by the
// business: "Mama Put rider".
func riderChatName(brand, branch string) string {
	base := strings.TrimSpace(brand)
	if base == "" {
		base = strings.TrimSpace(branch)
	}
	if name, err := commcontract.CleanDisplayName(base + " rider"); err == nil && base != "" {
		return name
	}
	return "Your rider"
}

// branchDisplayName is the branch's chat name, falling back rather than
// blocking the chat on an unusable name.
func branchDisplayName(brand, branch string) string {
	brand, branch = strings.TrimSpace(brand), strings.TrimSpace(branch)
	candidates := []string{branch, brand}
	if brand != "" && branch != "" && !strings.EqualFold(brand, branch) {
		candidates = append([]string{brand + " - " + branch}, candidates...)
	}
	for _, c := range candidates {
		if name, err := commcontract.CleanDisplayName(c); err == nil {
			return name
		}
	}
	return "Vendor"
}

func deliveryTitle(missionID string) string {
	ref := missionID
	if i := strings.LastIndexAny(ref, "_-"); i >= 0 && i+1 < len(ref) {
		ref = ref[i+1:]
	}
	if len(ref) > 6 {
		ref = ref[len(ref)-6:]
	}
	return "Delivery #" + strings.ToUpper(ref)
}
