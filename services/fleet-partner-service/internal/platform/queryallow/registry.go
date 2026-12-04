// Package queryallow is the allowlist of query parameters each corporate
// (tenant-scoped) GET collection route accepts.
//
// Spec 6 and 36 require explicit, allowlisted filters and the rejection of
// unknown ones. Before this registry only the CRM handlers enforced that; every
// other list route silently ignored an unrecognised parameter, which is the
// failure mode where a caller believes it narrowed a list and was handed
// everything instead. middleware.QueryAllowlist looks each request up here by
// its matched route pattern (gin FullPath) and rejects, with HTTP 422:
//
//   - any parameter the route does not declare;
//   - a parameter supplied more than once;
//   - a malformed limit, offset, cursor or boolean value (platform/pagination
//     holds the bounds: limit 1-200, offset 0-10000).
//
// Every route here was derived from the handler code that reads the query
// (c.Query and its helpers), not guessed, and cross-checked against what the
// Fleet web app sends (web/fleet/src/lib/services). A route that reads nothing
// is declared with no parameters, so a caller cannot pass one by mistake.
//
// Coverage is enforced by TestTenantListRoutesRejectUnknownQueryAndBadPaging
// (internal/integration): every mounted tenant GET route whose last path
// segment is static (a collection or singleton read) must appear here.
// Routes ending in a path parameter (single-record reads) are not required to.
//
// Adding a filter to a handler means adding its name here in the same change;
// TestRegistryCoversEveryQueryNameReadByHandlers fails if a handler reads a
// parameter name that no route declares.
package queryallow

import (
	"strings"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/filters"
)

// TenantPrefix is the mount point of the corporate tenant routes.
const TenantPrefix = "/fleet-partner/v1"

// Shorthands for the two pagination styles. A route declares exactly the one
// it implements.
const (
	// offsetPage expands to limit + offset (backward-compatible v1 lists).
	offsetPage = "@offset"
	// cursorPage expands to cursor + limit (opaque cursor lists).
	cursorPage = "@cursor"
	// limitOnly is a capped list with no continuation.
	limitOnly = "limit"
	// dualPage expands to limit + offset + cursor: an offset list that now
	// also pages by cursor (FLEET-6f keeps offset only for compatibility).
	// The handler refuses a request carrying both offset and cursor with 422.
	dualPage = "@offset+cursor"
)

// crmList are the parameters every CRM list endpoint already permitted through
// its own allowedQuery helper, kept identical so this registry is no stricter
// and no looser than the CRM contract.
func crmList(filters ...string) []string {
	return append(filters, cursorPage, "sort")
}

// dispatchBoard is the shared control-tower filter (dispatch.parseFilter);
// the board and control tower apply every field of it.
var dispatchBoard = []string{"branchId", "status", "service", "providerId", "vehicleOrTruckReference", "alertType", offsetPage}

// declared maps a GET route pattern below TenantPrefix to its parameters.
// Boolean parameters carry the ":bool" suffix.
var declared = map[string][]string{
	// Organization structure, staff and providers.
	"/branches":                     {},
	"/departments":                  {"branchId", "includeArchived:bool"},
	"/cost-centres":                 {"branchId", "includeArchived:bool"},
	"/teams":                        {"branchId", "departmentId", "includeArchived:bool"},
	"/locations":                    {"branchId", "locationType", "includeArchived:bool"},
	"/organization-settings":        {},
	"/organizations/current":        {},
	"/permissions":                  {},
	"/roles":                        {},
	"/staff":                        {cursorPage},
	"/staff/invitations":            {},
	"/staff/:staffId/role-bindings": {},
	"/organizations/:organizationId/activation-readiness":          {},
	"/organizations/:organizationId/capabilities":                  {},
	"/organizations/:organizationId/closure-status":                {},
	"/organizations/:organizationId/documents":                     {},
	"/organizations/:organizationId/documents/:documentId/preview": {},
	"/organizations/:organizationId/onboarding-status":             {},
	"/organizations/:organizationId/profile":                       {},
	"/organizations/:organizationId/representatives":               {},
	"/organizations/:organizationId/verification":                  {},
	"/organizations/:organizationId/wallet-provisioning":           {},
	"/providers":                            {cursorPage},
	"/providers/:membershipId/availability": {},
	// W5 / spec 64.3: restricted notes take no filters.
	"/providers/:membershipId/restricted-notes":       {},
	"/providers/:membershipId/branches":               {},
	"/providers/:membershipId/capabilities":           {},
	"/providers/:membershipId/compliance":             {},
	"/providers/:membershipId/declines":               {},
	"/providers/:membershipId/history":                {cursorPage},
	"/providers/:membershipId/policies":               {},
	"/providers/:membershipId/provisioning-status":    {},
	"/providers/:membershipId/qualifications":         {},
	"/providers/:membershipId/service-roles":          {},
	"/providers/:membershipId/statements":             {},
	"/providers/:membershipId/vehicles":               {"includeHistory:bool"},
	"/providers/:membershipId/sub-wallet":             {},
	"/providers/:membershipId/sub-wallet/allocations": {"status", "allocationType", cursorPage},
	"/providers/:membershipId/sub-wallet/statement":   {},
	"/providers/:membershipId/sub-wallet/withdrawals": {"status", cursorPage},
	"/managed-members":                                {cursorPage},
	"/managed-assets":                                 {"memberId", cursorPage},
	"/fleet-partner/operating-mode":                   {},
	"/dashboard":                                      {},

	// Approvals.
	"/approvals/requests":                       {limitOnly, "resourceType", "resourceId", "action", "status"},
	"/approvals/requests/:approvalId/decisions": {},
	"/approvals/requests/:approvalId/history":   {},
	"/approval-policies":                        {"resourceType", "action", "status", "origin"},
	"/approval-policies/:policyId/versions":     {},
	"/approval-delegations":                     {limitOnly, "delegatorId", "delegateId", "status"},

	// Audit, security, retention, background operations.
	"/audit-logs": {"branchId", "actorType", "actorId", "action", "resourceType", "resourceId",
		"requestId", "correlationId", "highRiskOnly:bool", "from", "to", cursorPage},
	// Same handler and filters as /audit-logs (spec 56.3/59.10 name).
	"/audit-events": {"branchId", "actorType", "actorId", "action", "resourceType", "resourceId",
		"requestId", "correlationId", "highRiskOnly:bool", "from", "to", cursorPage},
	"/security/sessions":                    {},
	"/privacy-settings":                     {},
	"/security-settings":                    {},
	"/legal-holds":                          {"scopeType", "scopeReference", "status", limitOnly},
	"/retention-policies":                   {},
	"/retention-runs/:runId/records":        {},
	"/jobs":                                 {limitOnly, "status", "jobType"},
	"/jobs/:jobId/attempts":                 {},
	"/scheduled-tasks":                      {limitOnly},
	"/scheduled-tasks/:taskId/runs":         {limitOnly},
	"/exports":                              {limitOnly},
	"/imports":                              {},
	"/imports/:importId/rows":               {},
	"/orders/imports":                       {},
	"/search":                               {limitOnly, "q", "subjectType", "exactReference", "status"},
	"/integrations/api-clients":             {},
	"/integrations/webhooks":                {},
	"/integrations/webhooks/:id/deliveries": {},
	"/synchronization/dead-letters":         {},
	"/synchronization/projections":          {},
	"/synchronization/reconciliation-cases": {},

	// Documents, eligibility, safety, compliance.
	"/documents": {limitOnly, "ownerType", "ownerId", "branchId", "category", "documentType",
		"lifecycleState", "visibility", "includeRetired:bool", "includeArchived:bool"},
	"/documents/reconciliation-cases": {"documentId"},
	"/documents/:documentId/deletion": {},
	"/documents/:documentId/history":  {},
	// Section 58.9 / 58.10 (W2) status histories: no query parameters.
	"/invoices/:invoiceId/status-history":           {},
	"/warehouse-receipts/:receiptId/status-history": {},
	"/documents/:documentId/verifications":          {},
	"/eligibility/decisions":                        {limitOnly, "subjectType", "subjectId", "operationType", "status", "currentOnly:bool"},
	"/eligibility/decisions/:decisionId/history":    {},
	"/eligibility/policies":                         {"policyKey"},
	"/safety/references":                            {limitOnly, "referenceType", "assignmentId", "platformTripId", "executingProviderId"},
	"/safety/references/:referenceId/history":       {},
	"/safety/reports":                               {},
	"/incidents":                                    {},
	"/incidents/:incidentId/investigations":         {},
	"/compliance/checks":                            {"subjectType", "subjectReference"},
	"/compliance/requirements":                      {},
	"/compliance/restrictions":                      {"subjectType", "subjectReference", "state"},
	"/compliance/status":                            {"subjectType", "subjectReference"},
	"/proof-policies":                               {},
	"/proof-records":                                {},

	// Finance and wallet.
	"/finance/operations":                      {"status", "operationType", "subjectId", limitOnly},
	"/finance/operations/:operationId/audit":   {limitOnly},
	"/finance/operations/:operationId/history": {limitOnly},
	"/finance/projections":                     {"projectionType", "freshness", "subjectId", limitOnly},
	"/finance/reconciliation-cases":            {"projectionType", "subjectId", limitOnly},
	"/wallet":                                  {"authoritative:bool"},
	"/wallet/policy":                           {},
	"/wallet/transactions":                     {"walletReference", "category", "direction", cursorPage},
	"/budgets":                                 {},
	"/claims":                                  {},
	"/compensation-rules":                      {},
	"/expenses":                                {},
	"/invoices":                                {},
	"/tax-periods":                             {}, // X2 (spec 64.5): no filters
	"/payroll-periods":                         {},
	"/receivables":                             {},
	"/receivables/:receivableId/ledger":        {},
	"/subcontractor-settlements":               {},

	// CRM (mirrors crm/http allowedQuery exactly).
	"/customers": crmList("status", "riskStatus", "customerType", "branchId", "accountOwnerUserId",
		"createdAfter", "createdBefore", "search"),
	"/customers/:customerId/contacts":               crmList("status", "contactPurpose"),
	"/customers/:customerId/locations":              crmList("locationType", "status"),
	"/customers/:customerId/credit-profile":         {},
	"/customers/:customerId/credit-profile/history": {cursorPage},
	"/customers/:customerId/history":                {cursorPage},
	"/leads":                                        crmList("status", "source", "ownerUserId", "branchId", "createdAfter", "createdBefore"),
	"/leads/:leadId/history":                        {cursorPage},
	"/sales/opportunities":                          crmList("stage", "customerId", "branchId", "accountOwnerUserId", "createdAfter", "createdBefore"),
	"/sales/opportunities/:opportunityId/history":   {cursorPage},
	"/quotations":                                   crmList("status", "customerId", "opportunityId", "branchId", "createdAfter", "createdBefore"),
	"/quotations/:quotationId/documents":            {},
	"/quotations/:quotationId/history":              {cursorPage},
	"/quotations/:quotationId/versions":             {cursorPage},
	"/contracts":                                    crmList("status", "customerId", "branchId", "createdAfter", "createdBefore"),
	"/contracts/:contractId/documents":              {},
	"/contracts/:contractId/history":                {cursorPage},
	"/contracts/:contractId/versions":               {cursorPage},
	"/service-level-agreements":                     crmList("status", "customerId", "contractId", "metricCode"),
	"/service-level-agreements/:slaId/history":      {cursorPage},
	"/service-level-agreements/:slaId/observations": crmList("outcome"),
	"/crm/notification-operations":                  crmList("status", "subjectId"),

	// Orders, shipments, packages, manifests.
	"/service-catalog":                     {limitOnly, "status", "category", "branchId", "cursor"},
	"/orders":                              {limitOnly, "status", "specStatus", "customerId", "branchId", "cursor"},
	"/orders/:orderId/history":             {},
	"/orders/:orderId/specialized-data":    {},
	"/orders/:orderId/stops":               {},
	"/shipments":                           {limitOnly, "status", "orderId", "branchId", "cursor"},
	"/shipments/:shipmentId/cargo-items":   {},
	"/shipments/:shipmentId/packages":      {},
	"/packages/:packageId/custody":         {},
	"/packages/:packageId/history":         {},
	"/custody-events":                      {"subjectType", "subjectReference"},
	"/manifests":                           {"status", "branchId"},
	"/recurring-orders":                    {"status"},
	"/private-assignments":                 {"status"},
	"/specialized/capabilities":            {},
	"/specialized/:capabilityCode/records": {},

	// Dispatch, routes, tracking.
	"/dispatch/board":        dispatchBoard,
	"/control-tower":         dispatchBoard,
	"/dispatch/unassigned":   {"branchId"},
	"/dispatch/candidates":   {"orderId", "shipmentId", "routeId", "routeStopId", "branchId"},
	"/dispatch/plans":        {"branchId", "status", dualPage},
	"/routes":                {"branchId", "status", "service", "providerId", "vehicleOrTruckReference", dualPage},
	"/routes/:routeId/stops": {},
	"/tracking":              {"providerId", "vehicleOrTruckReference", dualPage},
	"/geofences":             {"branchId", dualPage},
	"/geofence-events":       {"geofenceId", "canonicalTripReference", "eventRule", "branchId", "from", "to", dualPage},
	"/alerts":                {"branchId", "status", "alertType", dualPage},
	"/rescue-cases":          {"branchId", "status", "triggerType", dualPage},

	// Marketplace.
	"/marketplace/offers":                            {limitOnly, "status", "branchId", "cursorSortValue", "cursorLastId"},
	"/marketplace/assignments":                       {limitOnly, "status", "branchId", "cursorSortValue", "cursorLastId"},
	"/marketplace/assignments/:assignmentId/history": {},
	"/marketplace/metrics":                           {},
	"/marketplace/requests/:projectionId/candidates": {},
	"/marketplace/trips":                             {"status", "sourceService", "membershipId", dualPage},

	// Workforce. Offset lists also continue by cursor (FLEET-6f); the
	// qualification and course catalogues page only when asked to.
	"/workforce/profiles":   {"branchId", "status", dualPage},
	"/provider-performance": {"from", "to", "branchId", "providerId", cursorPage},
	"/shifts":               {"branchId", "status", dualPage},
	"/shift-templates":      {"branchId", "status", dualPage},
	"/leave":                {"status", dualPage},
	"/qualifications":       {cursorPage},
	"/training/courses":     {cursorPage},
	"/training/enrollments": {"membershipId", "status", dualPage},

	// Assets and maintenance.
	"/assets":                                     {"branchId", "status", dualPage},
	"/assets/:assetId/compliance":                 {},
	"/assets/:assetId/costs":                      {},
	"/assets/:assetId/documents":                  {},
	"/assets/:assetId/history":                    {},
	"/assets/:assetId/meter-readings":             {"meterType"},
	"/inspections":                                {"status", cursorPage},
	"/inspection-templates":                       {},
	"/defects":                                    {"assetId", "status", "severity"},
	"/tyres":                                      {"assetId", "status"},
	"/breakdowns":                                 {},
	"/fuel-records":                               {cursorPage},
	"/maintenance/schedules":                      {cursorPage},
	"/maintenance/work-orders":                    {},
	"/maintenance/work-orders/:workOrderId/tasks": {},
	"/maintenance/work-orders/:workOrderId/parts": {},
	"/inventory/parts":                            {},
	"/inventory/stock-movements":                  {},

	// Warehouse.
	"/warehouses":                           {},
	"/warehouses/:warehouseId/locations":    {},
	"/inventory":                            {},
	"/inventory-items":                      {"ownerType", "ownerReference", "sku", "itemType", "status", cursorPage},
	"/inventory/:inventoryItemId/movements": {},
	"/dock-appointments":                    {},
	"/fulfilment-orders":                    {},
	"/returns":                              {},
	"/terminal-transfers":                   {},
	"/yard-visits":                          {},

	// Engagement.
	"/communications/threads":                    {},
	"/communications/threads/:threadId/messages": {},
	"/escalations":                               {},
	"/notification-rules":                        {},
	"/quality/cases":                             {},
	"/sla/measurements":                          {},
	"/support/cases":                             {},

	// Section 51 warehouse operations.
	"/warehouse-receipts":                   {},
	"/putaway-tasks":                        {},
	"/pick-waves":                           {},
	"/pick-tasks":                           {},
	"/packing-units":                        {},
	"/yard-visits/:yardVisitId/gate-events": {},

	// Section 22/52 analytical finance.
	"/receivables/ageing":      {},
	"/profitability":           {"dimension", "from", "to"},
	"/profitability/snapshots": {},
	"/cost-allocations":        {},

	// Section 53 exceptions and preferences.
	"/exceptions":               {},
	"/sla-breaches":             {},
	"/notification-preferences": {},

	// Section 24/54 analytics.
	"/reports":               {},
	"/report-runs":           {},
	"/recommendations":       {},
	"/model-versions":        {},
	"/automation-rules":      {},
	"/automation-executions": {},

	// Section 28/56 governance.
	"/security-events":  {"eventType", "severity", "actorId", "sessionId", "source", "from", "to", cursorPage},
	"/privacy-requests": {},
}

var schemas = buildSchemas()

// dualPaging records the routes declared with dualPage.
var dualPaging = map[string]bool{}

func buildSchemas() map[string]filters.Schema {
	out := make(map[string]filters.Schema, len(declared))
	for path, params := range declared {
		fields := map[string]filters.Field{}
		for _, param := range params {
			if param == dualPage {
				dualPaging["GET "+TenantPrefix+path] = true
			}
			for name, field := range expand(param) {
				fields[name] = field
			}
		}
		out["GET "+TenantPrefix+path] = filters.Schema{Fields: fields}
	}
	return out
}

func expand(param string) map[string]filters.Field {
	switch param {
	case offsetPage:
		return map[string]filters.Field{"limit": {Kind: filters.KindLimit}, "offset": {Kind: filters.KindOffset}}
	case cursorPage:
		return map[string]filters.Field{"cursor": {Kind: filters.KindCursor}, "limit": {Kind: filters.KindLimit}}
	case dualPage:
		return map[string]filters.Field{"cursor": {Kind: filters.KindCursor},
			"limit": {Kind: filters.KindLimit}, "offset": {Kind: filters.KindOffset}}
	case "limit":
		return map[string]filters.Field{"limit": {Kind: filters.KindLimit}}
	case "offset":
		return map[string]filters.Field{"offset": {Kind: filters.KindOffset}}
	case "cursor":
		return map[string]filters.Field{"cursor": {Kind: filters.KindCursor}}
	}
	if name, ok := strings.CutSuffix(param, ":bool"); ok {
		return map[string]filters.Field{name: {Kind: filters.KindBool}}
	}
	return map[string]filters.Field{param: {Kind: filters.KindString}}
}

// Lookup returns the allowlist schema for a route pattern, as gin reports it
// through FullPath(). ok is false for routes that are not declared.
func Lookup(method, fullPath string) (filters.Schema, bool) {
	schema, ok := schemas[method+" "+fullPath]
	return schema, ok
}

// DualPaging reports whether a declared route key ("GET <full path>") accepts
// both offset and cursor paging while it migrates to cursors.
func DualPaging(key string) bool {
	return dualPaging[key]
}

// Declared returns every declared route key ("GET <full path>").

func Declared() []string {
	out := make([]string, 0, len(schemas))
	for key := range schemas {
		out = append(out, key)
	}
	return out
}

// Names returns every parameter name declared by any route.
func Names() map[string]bool {
	out := map[string]bool{}
	for _, schema := range schemas {
		for name := range schema.Fields {
			out[name] = true
		}
	}
	return out
}
