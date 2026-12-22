package orders

import (
	"context"
	"encoding/json"
	"strings"
)

// Vendor order context.
//
// The kitchen needs a little more than the money and the lines: who the
// order is for, roughly where it is going, the choices made on each dish and,
// for a platform delivery, which rider is coming. All of it is already held
// by this service (the parent order's snapshots, the frozen cart lines and
// the recorded Dispatch facts); this file only reads it for vendor views.
//
// Privacy: the vendor sees a first name and an area, never the phone number
// or the full street address, and never the customer's chat reference.
//
// Every read here is best-effort. A fault leaves the order without the extra
// fields; the vendor order read itself never fails because of them.

func (s *Service) attachVendorContext(ctx context.Context, orders []VendorOrder) {
	if s == nil || s.store == nil || s.store.db == nil || len(orders) == 0 {
		return
	}
	parentIDs := make([]string, 0, len(orders))
	lineIDs := []string{}
	platformIDs := []string{}
	seen := map[string]bool{}
	for _, order := range orders {
		if !seen[order.ParentOrderID] {
			seen[order.ParentOrderID] = true
			parentIDs = append(parentIDs, order.ParentOrderID)
		}
		for _, line := range order.Lines {
			lineIDs = append(lineIDs, line.ID)
		}
		if order.DeliveryResponsibility == DeliveryPlatform {
			platformIDs = append(platformIDs, order.ID)
		}
	}

	type parentContext struct {
		pickup   bool
		address  AddressSnapshot
		receiver ReceiverSnapshot
	}
	parents := map[string]parentContext{}
	if rows, err := s.store.db.Query(ctx, `
		SELECT p.id,p.selected_fulfilment_mode,
		       COALESCE(COALESCE(p.operational_address_snapshot,p.address_snapshot),'{}'::jsonb),
		       p.has_receiver,
		       COALESCE(COALESCE(p.operational_receiver_snapshot,p.receiver_snapshot),'{}'::jsonb)
		  FROM commerce_parent_orders p
		 WHERE p.id=ANY($1)`, parentIDs); err == nil {
		for rows.Next() {
			var id, mode string
			var hasReceiver bool
			var addressJSON, receiverJSON []byte
			if rows.Scan(&id, &mode, &addressJSON, &hasReceiver, &receiverJSON) != nil {
				continue
			}
			var item parentContext
			item.pickup = strings.EqualFold(mode, "PICKUP")
			_ = json.Unmarshal(addressJSON, &item.address)
			if hasReceiver {
				_ = json.Unmarshal(receiverJSON, &item.receiver)
			}
			parents[id] = item
		}
		rows.Close()
	}

	options := map[string]json.RawMessage{}
	if len(lineIDs) > 0 {
		if rows, err := s.store.db.Query(ctx, `
			SELECT order_line_id,options FROM commerce_order_cart_item_snapshots
			 WHERE order_line_id=ANY($1)`, lineIDs); err == nil {
			for rows.Next() {
				var id string
				var raw json.RawMessage
				if rows.Scan(&id, &raw) == nil && hasOptions(raw) {
					options[id] = raw
				}
			}
			rows.Close()
		}
	}

	facts := map[string][]deliveryFact{}
	if len(platformIDs) > 0 {
		if read, err := s.store.customerDeliveryFacts(ctx, platformIDs); err == nil {
			facts = read
		}
	}

	for i := range orders {
		order := &orders[i]
		if parent, ok := parents[order.ParentOrderID]; ok {
			order.CustomerFirstName = firstName(parent.receiver.ReceiverName)
			if !parent.pickup {
				order.DeliveryArea = deliveryArea(parent.address)
			}
		}
		for j := range order.Lines {
			if raw, ok := options[order.Lines[j].ID]; ok {
				order.Lines[j].Options = raw
			}
		}
		if order.DeliveryResponsibility == DeliveryPlatform && order.Delivery == nil {
			if view := deriveCustomerDelivery(*order, facts[order.ID]); view != nil {
				// The rider chat is the customer's; the vendor never joins it.
				view.ChatReference = ""
				order.Delivery = view
			}
		}
	}
}

// firstName is the first word of a receiver name: "Adaeze Okafor" → "Adaeze".
func firstName(name string) string {
	fields := strings.Fields(name)
	if len(fields) == 0 {
		return ""
	}
	return fields[0]
}

// deliveryArea is a short, non-identifying place for the kitchen: the saved
// place title ("Home", "Office") is personal, so the area comes from the
// address itself — its second part when there are several ("12 Ibb Way,
// Lokoja, Kogi" → "Lokoja"), else the whole short address.
func deliveryArea(address AddressSnapshot) string {
	parts := []string{}
	for _, part := range strings.Split(address.Address, ",") {
		if p := strings.TrimSpace(part); p != "" {
			parts = append(parts, p)
		}
	}
	switch {
	case len(parts) >= 2:
		return parts[1]
	case len(parts) == 1 && len(parts[0]) <= 40:
		return parts[0]
	}
	return ""
}

// hasOptions reports whether a frozen options value holds any choice.
func hasOptions(raw json.RawMessage) bool {
	var list []json.RawMessage
	return json.Unmarshal(raw, &list) == nil && len(list) > 0
}
