package events

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
)

// Payload-qualified Section 61 names (X3, ADR-019).
//
// ADR-013 keeps the stored domain name and renames on the wire. Some stored
// events cover several Section 61 facts at once: one
// "organization.approval.decided" row is a step completion, a final approval
// or a final rejection depending on the outcome, and one "geofence.triggered"
// row is an entry, an exit or a dwell depending on the rule that fired.
// Emitting a second stored event for the same change would make automation
// rules and webhooks see the change twice, so the wire name is computed from
// the stored name AND the payload the change already carries. The rule is
// deterministic, so the outbox column, the signed HTTP delivery and the Redis
// stream all agree.

type qualifiedRule struct {
	// outputs lists every Section 61 name the rule can produce. The contract
	// test requires each to be catalogued.
	outputs []string
	resolve func(payload map[string]any) string
}

func field(payload map[string]any, key string) string {
	value, ok := payload[key]
	if !ok || value == nil {
		return ""
	}
	switch typed := value.(type) {
	case string:
		return strings.ToUpper(strings.TrimSpace(typed))
	case bool:
		if typed {
			return "TRUE"
		}
		return "FALSE"
	default:
		return strings.ToUpper(fmt.Sprint(typed))
	}
}

// changed reports whether the payload's status moved: a payload without the
// previous value is treated as a change (older emitters never recorded it).
func changed(payload map[string]any, current, previous string) bool {
	if _, ok := payload[previous]; !ok {
		return true
	}
	return field(payload, current) != field(payload, previous)
}

// byValue maps one payload field onto Section 61 names.
func byValue(key string, names map[string]string) qualifiedRule {
	return byValueChanged(key, "", names)
}

// byValueChanged is byValue that only renames when the field differs from
// the payload's previous value (when the payload carries one).
func byValueChanged(key, previous string, names map[string]string) qualifiedRule {
	outputs := make([]string, 0, len(names))
	seen := map[string]bool{}
	for _, name := range names {
		if !seen[name] {
			seen[name] = true
			outputs = append(outputs, name)
		}
	}
	return qualifiedRule{outputs: outputs, resolve: func(payload map[string]any) string {
		if previous != "" && !changed(payload, key, previous) {
			return ""
		}
		return names[field(payload, key)]
	}}
}

var qualifiedRules = map[string]qualifiedRule{
	// 61.1: a decision that completes a step, approves or rejects.
	"organization.approval.decided": {
		outputs: []string{"approval.approved", "approval.rejected", "approval.step_completed"},
		resolve: func(p map[string]any) string {
			switch field(p, "status") {
			case "APPROVED":
				return "approval.approved"
			case "REJECTED":
				return "approval.rejected"
			}
			if field(p, "stepCompleted") == "TRUE" {
				return "approval.step_completed"
			}
			return ""
		},
	},
	// 61.3: the tracking projection names the kind of change it applied.
	"tracking_projection.updated": byValue("change", map[string]string{
		"CREATED":          "trip_projection.created",
		"STATE_CHANGED":    "trip_projection.state_changed",
		"LOCATION_UPDATED": "trip_projection.location_updated",
		"COMPLETED":        "trip_projection.completed",
		"CANCELLED":        "trip_projection.cancelled",
	}),
	// 61.4
	"organization.customer_credit.hold_changed": {
		outputs: []string{"customer.credit_hold_created", "customer.credit_hold_lifted"},
		resolve: func(p map[string]any) string {
			now, before := field(p, "blocking"), field(p, "previousBlocking")
			switch {
			case now == "TRUE" && before != "TRUE":
				return "customer.credit_hold_created"
			case now == "FALSE" && before == "TRUE":
				return "customer.credit_hold_lifted"
			}
			return ""
		},
	},
	"organization.sales_lead.status_changed": byValue("status", map[string]string{
		"QUALIFIED": "lead.qualified", "DISQUALIFIED": "lead.lost",
	}),
	"organization.sla.outcome_recorded": byValue("outcome", map[string]string{"MISSED": "sla.breached"}),
	"organization.orders.order.status_changed": byValueChanged("status", "previousStatus", map[string]string{
		"READY_FOR_DISPATCH": "transport_order.ready_for_dispatch",
		"IN_PROGRESS":        "transport_order.in_execution",
		"COMPLETED":          "transport_order.completed",
	}),
	"shipment.status_projected": byValue("status", map[string]string{
		"PICKED_UP": "shipment.picked_up", "IN_TRANSIT": "shipment.in_transit", "AT_HUB": "shipment.at_hub",
		"OUT_FOR_DELIVERY": "shipment.out_for_delivery", "DELIVERED": "shipment.delivered",
		"DELIVERY_FAILED": "shipment.delivery_failed", "RETURNING": "shipment.returning",
		"RETURNED": "shipment.returned", "EXCEPTION": "shipment.exception",
	}),
	"package.status_changed": {
		outputs: []string{"package.loaded", "package.unloaded", "package.delivered"},
		resolve: func(p map[string]any) string {
			switch field(p, "status") {
			case "LOADED":
				return "package.loaded"
			case "DELIVERED":
				return "package.delivered"
			case "RECEIVED", "SORTED":
				switch field(p, "previousStatus") {
				case "LOADED", "IN_TRANSIT", "OUT_FOR_DELIVERY":
					return "package.unloaded"
				}
			}
			return ""
		},
	},
	// 61.5
	"geofence.triggered": byValue("eventRule", map[string]string{
		"ENTER": "geofence.entered", "EXIT": "geofence.exited", "DWELL": "geofence.dwell_exceeded",
	}),
	"stock_movement.recorded": {
		outputs: []string{"stock.adjusted", "stock.moved"},
		resolve: func(p map[string]any) string {
			if strings.Contains(field(p, "movementType"), "ADJUST") {
				return "stock.adjusted"
			}
			return "stock.moved"
		},
	},
	// 61.6
	"claim.updated": byValueChanged("status", "previousStatus", map[string]string{
		"SUBMITTED": "claim.submitted", "APPROVED": "claim.approved", "PARTIALLY_APPROVED": "claim.approved",
		"REJECTED": "claim.rejected", "SETTLED": "claim.settled", "CLOSED": "claim.closed",
	}),
	// 61.8
	"organization.provider_allocation.decided": byValue("status", map[string]string{"APPROVED": "wallet_allocation.approved"}),
	"fleet.finance.projection.reconciled": byValue("reconciliationStatus", map[string]string{
		"DEAD_LETTER": "wallet_projection.reconciliation_failed",
	}),
	"support_case_projection.updated": byValueChanged("status", "previousStatus", map[string]string{
		"RESOLVED": "support_case.resolved", "CLOSED": "support_case.closed",
	}),
	"notification_rule.updated": {
		outputs: []string{"notification_rule.disabled"},
		resolve: func(p map[string]any) string {
			if field(p, "enabled") == "FALSE" && field(p, "previousEnabled") != "FALSE" {
				return "notification_rule.disabled"
			}
			return ""
		},
	},
	"webhook.delivery_failed": byValue("status", map[string]string{"DEAD_LETTERED": "webhook_delivery.dead_lettered"}),
}

// Section61NameFor returns the Section 61 wire name of a stored event, using
// the payload where the stored name covers several Section 61 facts. It
// falls back to Section61Name.
func Section61NameFor(eventType string, payload []byte) string {
	if rule, ok := qualifiedRules[stripVersion(eventType)]; ok && len(payload) > 0 {
		var decoded map[string]any
		if json.Unmarshal(payload, &decoded) == nil {
			if name := rule.resolve(decoded); name != "" {
				return name
			}
		}
	}
	return Section61Name(eventType)
}

// Section61QualifiedNames returns every name a payload-qualified rule can
// produce, sorted (the contract test proves each is catalogued).
func Section61QualifiedNames() []string {
	seen := map[string]bool{}
	for _, rule := range qualifiedRules {
		for _, name := range rule.outputs {
			seen[name] = true
		}
	}
	out := make([]string, 0, len(seen))
	for name := range seen {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

// Section61QualifiedSources returns the stored names (without version) that
// have a payload-qualified rule.
func Section61QualifiedSources() []string {
	out := make([]string, 0, len(qualifiedRules))
	for name := range qualifiedRules {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}
