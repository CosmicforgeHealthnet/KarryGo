package orders

// Rider chats for Karryam (Dispatch) riders. Dispatch already sends Vendor
// every mission change in its own transaction, with the rider's id and
// customer-safe first name, so Vendor opens, swaps and closes the chats from
// that feed in the transaction that records it:
//
//   - the vendor and the rider, per vendor order;
//   - the customer and the rider, per Dispatch mission (one delivery can carry
//     several of the customer's vendor orders; each reports the same mission
//     version, and communication-service applies a version once).

import (
	"context"
	"encoding/json"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	vendorevents "cosmicforge/logistics/services/vendor-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

type platformRiderFacts struct {
	ProviderRef       string `json:"providerRef"`
	ProviderFirstName string `json:"providerFirstName"`
}

// platformRiderChatAction is what a Dispatch event means for rider chats.
func platformRiderChatAction(eventType string, rider platformRiderFacts) riderChatMove {
	switch strings.ToUpper(strings.TrimSpace(eventType)) {
	case "PROVIDER_ASSIGNED", "PROVIDER_REASSIGNED":
		// A reassignment mid-search can carry no rider yet; the chat waits
		// for the one that names the new rider.
		if commcontract.ValidRef(strings.TrimSpace(rider.ProviderRef)) {
			return riderChatAssert
		}
		// The rider dropped out and a new one is being found: the old one
		// loses the chats now, not when the next one is assigned.
		if strings.EqualFold(strings.TrimSpace(eventType), "PROVIDER_REASSIGNED") {
			return riderChatVacate
		}
	case "DELIVERED":
		return riderChatCloseCompleted
	case "DELIVERY_FAILED":
		return riderChatCloseCancelled
	}
	return riderChatKeep
}

type riderChatMove int

const (
	riderChatKeep riderChatMove = iota
	// riderChatAssert opens the chats or, if open, makes this rider the one in
	// them: the previous rider loses access at once.
	riderChatAssert
	// riderChatVacate takes the rider out of the open chats until the next
	// one is assigned.
	riderChatVacate
	riderChatCloseCompleted
	riderChatCloseCancelled
)

// platformRiderName is the rider as the customer and vendor see them: first
// name only, from Dispatch's customer-safe display.
func platformRiderName(first string) string {
	if name, err := commcontract.CleanDisplayName(first); err == nil {
		return name
	}
	return "Your rider"
}

// appendPlatformRiderChatEvents records the rider-chat consequence of one
// newly recorded Dispatch event for one vendor order.
func appendPlatformRiderChatEvents(ctx context.Context, tx pgx.Tx, outbox *vendorevents.DomainPublisher, event LogisticsOrderEvent, order VendorOrder) error {
	if outbox == nil || event.Source != LogisticsDispatch || event.SourceVersion < 1 {
		return nil
	}
	var rider platformRiderFacts
	_ = json.Unmarshal(event.Payload, &rider)
	move := platformRiderChatAction(event.EventType, rider)
	if move == riderChatKeep {
		return nil
	}
	mission := strings.TrimSpace(event.MissionRef)
	if !commcontract.ValidRef(mission) || !commcontract.ValidRef(order.ID) {
		return nil
	}
	customerRef := "dsp-" + mission
	publish := func(eventType, sourceRef string, payload any) error {
		return outbox.Publish(ctx, tx, eventType, "DispatchMission", sourceRef, event.SourceVersion, order.BusinessID, event.EventID, "", payload)
	}
	if move == riderChatVacate {
		if err := publish(commcontract.EventParticipantRemoved, order.ID, commcontract.ParticipantRemoved{Kind: commcontract.KindVendorRider, SourceRef: order.ID, Slot: commcontract.SlotRider}); err != nil {
			return err
		}
		return publish(commcontract.EventParticipantRemoved, customerRef, commcontract.ParticipantRemoved{Kind: commcontract.KindCustomerRider, SourceRef: customerRef, Slot: commcontract.SlotRider})
	}
	if move != riderChatAssert {
		reason := commcontract.CloseCompleted
		if move == riderChatCloseCancelled {
			reason = commcontract.CloseCancelled
		}
		if err := publish(commcontract.EventThreadClosed, order.ID, commcontract.ThreadClosed{Kind: commcontract.KindVendorRider, SourceRef: order.ID, Reason: reason}); err != nil {
			return err
		}
		return publish(commcontract.EventThreadClosed, customerRef, commcontract.ThreadClosed{Kind: commcontract.KindCustomerRider, SourceRef: customerRef, Reason: reason})
	}

	var branchName, brandName string
	if err := tx.QueryRow(ctx, `
		SELECT COALESCE(b.display_name, ''), COALESCE(br.display_name, '')
		  FROM vendor_branches b
		  LEFT JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = b.business_id
		 WHERE b.id = $1 AND b.business_id = $2`, order.BranchID, order.BusinessID).Scan(&branchName, &brandName); err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return err
	}
	riderP := commcontract.Participant{
		Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch,
		ActorID: strings.TrimSpace(rider.ProviderRef), DisplayName: platformRiderName(rider.ProviderFirstName),
	}
	title := "Delivery for " + chatTitle(order.ID)
	if err := publish(commcontract.EventThreadOpened, order.ID, commcontract.ThreadOpened{
		Kind: commcontract.KindVendorRider, SourceRef: order.ID, Title: title,
		Participants: []commcontract.Participant{
			{Slot: commcontract.SlotVendor, ActorType: commcontract.ActorVendorBranch, ActorID: order.BranchID, DisplayName: BranchChatName(brandName, branchName)},
			riderP,
		},
	}); err != nil {
		return err
	}
	return publish(commcontract.EventThreadOpened, customerRef, commcontract.ThreadOpened{
		Kind: commcontract.KindCustomerRider, SourceRef: customerRef, Title: "Your delivery",
		Participants: []commcontract.Participant{
			{Slot: commcontract.SlotCustomer, ActorType: commcontract.ActorCustomer, ActorID: order.CustomerID, DisplayName: customerChatName},
			riderP,
		},
	})
}
