package events

import (
	"sort"
	"strings"
)

// Section 61 naming (ADR-005).
//
// Fleet's features historically publish detailed domain names such as
// "organization.orders.order.confirmed.v1". Those names stay the STORED
// event_type, because organization automation rules, webhook subscriptions
// and analytics already key on them. Everything that leaves Fleet carries the
// Section 61 name instead, computed here: the ".vN" suffix is dropped (the
// version travels as schemaVersion) and a domain prefix is renamed where
// Section 61 uses a different aggregate name.

// section26Names are the Section 26.2 canonical names. They are already
// platform contract names and are only stripped of their suffix.
var section26Names = map[string]bool{
	"organization.status_changed":              true,
	"organization.provider.provisioned":        true,
	"organization.provider.membership_changed": true,
}

// prefixRenames maps a Fleet domain prefix onto its Section 61 aggregate
// prefix. Longest prefix wins; the remainder of the name is kept.
var prefixRenames = []struct{ from, to string }{
	{"organization.provider_allocation.", "wallet_allocation."},
	{"organization.provider_withdrawal.", "provider_withdrawal."},
	{"organization.provider.", "provider_membership."},
	{"organization.offer.", "organization_offer."},
	{"organization.assignment.", "assignment."},
	{"organization.orders.order.", "transport_order."},
	{"organization.shipments.shipment.", "shipment."},
	{"organization.shipments.cargo_item.", "cargo_item."},
	{"organization.sales_lead.", "lead."},
	{"organization.sales_opportunity.", "opportunity."},
	{"organization.quotation.", "quotation."},
	{"organization.contract.", "contract."},
	{"organization.sla.", "sla."},
	{"organization.crm_customer.", "customer."},
	{"organization.crm_contact.", "customer_contact."},
	{"organization.crm_location.", "customer_location."},
	{"organization.customer_credit.", "customer_credit."},
	{"organization.approval_policy.", "approval_policy."},
	{"organization.approval.", "approval."},
	{"organization.document.", "document."},
	{"organization.servicecatalog.item.", "service_catalog_item."},
	{"defect.", "asset_defect."},
	{"restriction.", "operational_restriction."},
	{"fuel_record.", "fuel_transaction."},
	{"support_case_projection.", "support_case."},
	{"webhook.subscription_", "webhook_subscription."},
	{"webhook.delivery_", "webhook_delivery."},
}

// exactRenames covers names whose Section 61 form is not a prefix swap.
var exactRenames = map[string]string{
	"tracking_projection.updated":      "trip_projection.updated",
	"tracking_projection.gap_detected": "projection.gap_detected",
	"tracking_projection.reconciled":   "projection.reconciled",
	"webhook.secret_rotated":           "webhook_subscription.secret_rotated",
	"webhook.disabled":                 "webhook_subscription.disabled",
	// Section 61.2 membership states.
	"organization.provider.membership_expired":      "provider_membership.expired",
	"organization.provider.temporarily_unavailable": "provider_membership.unavailable",
	// X3 (ADR-019): the spec catalogue name of a fact Fleet already stores
	// under another name. One stored event, one wire name; nothing is
	// emitted twice.
	"organization.business_submitted":             "organization.submitted",
	"role_binding.created":                        "user_roles.changed",
	"organization.provider.association_accepted":  "provider_membership.accepted",
	"organization.provider.removed":               "provider_membership.ended",
	"organization.provider.capabilities_changed":  "provider_service_role.changed",
	"leave.created":                               "leave.requested",
	"training.assigned":                           "training.enrolled",
	"performance_snapshot.generated":              "provider_performance.snapshot_created",
	"organization.request.declined":               "organization_offer.rejected",
	"organization.assignment.execution_requested": "assignment.starting",
	"organization.assignment.started":             "assignment.active",
	"defect.deferred":                             "asset_defect.updated",
	"defect.repair_started":                       "asset_defect.updated",
	"asset.blocked":                               "asset.restricted",
	"work_order.pending_approval":                 "work_order.submitted",
	"work_order.in_progress":                      "work_order.started",
	"route_plan.replanned":                        "route_plan.reoptimization_requested",
	"part.reorder_required":                       "stock.reorder_threshold_reached",
	"fuel_record.created":                         "fuel_transaction.recorded",
	"fuel_record.approved":                        "fuel_transaction.decided",
	"fuel_record.rejected":                        "fuel_transaction.decided",
	"restriction.applied":                         "operational_restriction.created",
	"restriction.cleared":                         "operational_restriction.lifted",
	"incident.created":                            "incident.reported",
	"proof_record.created":                        "proof.submitted",
	"package.exception_recorded":                  "package.exception",
	"dock_appointment.loading":                    "dock_appointment.started",
	"dock_appointment.unloading":                  "dock_appointment.started",
	"yard_visit.check_in":                         "yard_visit.checked_in",
	"yard_visit.check_out":                        "yard_visit.checked_out",
	"expense.approved":                            "expense.decided",
	"payroll_period.posted":                       "payroll_period.finalized",
	"organization.provider_allocation.confirmed":  "wallet_allocation.succeeded",
	"fleet.finance.projection.updated":            "wallet_projection.updated",
	"report_run.ready":                            "report_run.completed",
	"bulk_import.created":                         "import.requested",
}

// Section61Name returns the Section 61 wire name for a stored event type.
// It is idempotent: a name already in Section 61 form is returned unchanged.
func Section61Name(eventType string) string {
	name := stripVersion(eventType)
	if section26Names[name] {
		return name
	}
	if renamed, ok := exactRenames[name]; ok {
		return renamed
	}
	best := -1
	for i, rename := range prefixRenames {
		if strings.HasPrefix(name, rename.from) && (best < 0 || len(rename.from) > len(prefixRenames[best].from)) {
			best = i
		}
	}
	if best >= 0 {
		return prefixRenames[best].to + strings.TrimPrefix(name, prefixRenames[best].from)
	}
	return name
}

func stripVersion(eventType string) string {
	if !hasVersionSuffix(eventType) {
		return eventType
	}
	return eventType[:strings.LastIndex(eventType, ".v")]
}

// Data classifications and retention classes (Section 61 metadata).
const (
	ClassificationInternal     = "internal"
	ClassificationConfidential = "confidential"
	RetentionOperational       = "operational"
	RetentionFinancial         = "financial"
	RetentionAudit             = "audit"
	RetentionPersonal          = "personal"
)

var financialPrefixes = []string{
	"invoice.", "receivable.", "expense.", "payroll_period.", "payroll_entry.", "wallet_allocation.",
	"provider_withdrawal.", "fleet.finance.", "fleet.settlement_instruction.", "credit_note.",
	"budget.", "cost_allocation.", "subcontractor_settlement.", "fleet.compensation", "wallet_projection.",
	"corporate.invoice.", "asset_cost.", "profitability.", "settlement.", "wallet.",
}

var auditPrefixes = []string{
	"legal_hold.", "security.", "privacy_request.", "privacy_settings.", "api_client.",
	"webhook_subscription.", "role.", "role_binding.", "user_roles.", "approval.", "approval_policy.",
	"export.", "retention_action.",
}

var personalPrefixes = []string{
	"provider_membership.", "organization_user.", "workforce_profile.", "leave.", "training.",
	"incident.", "managed_member.", "qualification.", "provider_qualification.", "shift_assignment.",
	"customer_contact.",
}

// DefaultMetadata classifies an event by its Section 61 name. Events never
// carry raw secrets (see the forbidden-field lists); the classification
// governs retention and who may subscribe.
func DefaultMetadata(eventType string) EnvelopeMetadata {
	name := Section61Name(eventType)
	for _, prefix := range financialPrefixes {
		if strings.HasPrefix(name, prefix) {
			return EnvelopeMetadata{Classification: ClassificationConfidential, RetentionClass: RetentionFinancial}
		}
	}
	for _, prefix := range auditPrefixes {
		if strings.HasPrefix(name, prefix) {
			return EnvelopeMetadata{Classification: ClassificationConfidential, RetentionClass: RetentionAudit}
		}
	}
	for _, prefix := range personalPrefixes {
		if strings.HasPrefix(name, prefix) {
			return EnvelopeMetadata{Classification: ClassificationConfidential, RetentionClass: RetentionPersonal}
		}
	}
	return EnvelopeMetadata{Classification: ClassificationInternal, RetentionClass: RetentionOperational}
}

// MatchesEventPattern reports whether a Section 61 event name matches an
// allowlist pattern: "*" matches everything, "prefix.*" matches a family,
// anything else must match exactly. Patterns may be written with or without
// a ".v1" suffix; they are normalized to Section 61 form first.
func MatchesEventPattern(pattern, section61Name string) bool {
	pattern = strings.TrimSpace(pattern)
	switch {
	case pattern == "":
		return false
	case pattern == "*":
		return true
	case strings.HasSuffix(pattern, ".*"):
		return strings.HasPrefix(section61Name, strings.TrimSuffix(pattern, "*"))
	default:
		return Section61Name(pattern) == section61Name
	}
}

// Section61Catalogue returns every Section 61 event name Fleet produces,
// sorted. The AsyncAPI document docs/asyncapi/section61-events.asyncapi.json
// is generated from this list and the contract test
// internal/section61contract proves every event type the source emits is in
// it.
func Section61Catalogue() []string {
	out := make([]string, 0, len(section61Produced))
	for name := range section61Produced {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

// Section61Families returns the dynamic event families (name prefixes whose
// final segment is a state computed at runtime).
func Section61Families() []string {
	out := append([]string(nil), section61DynamicFamilies...)
	sort.Strings(out)
	return out
}

// InSection61Catalogue reports whether a wire name is catalogued, either
// exactly or as a member of a dynamic family.
func InSection61Catalogue(section61Name string) bool {
	if section61Produced[section61Name] {
		return true
	}
	for _, family := range section61DynamicFamilies {
		if strings.HasPrefix(section61Name, family) {
			return true
		}
	}
	return false
}
