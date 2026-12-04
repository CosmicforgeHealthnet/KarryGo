// Package routecatalogue enumerates every live route Fleet mounts, from each
// feature's own route manifest (the real TenantRoutes()/InternalRoutes()
// methods, called with nil-safe constructors) plus the hand-maintained list
// of routes registered directly by the packages that predate the manifest
// convention and the static platform routes.
//
// It is the single enumeration shared by internal/section28contract (risk,
// object-authorization and service-scope coverage) and by the OpenAPI
// generator docs/openapi/generate_core.go, so the route set those two see
// can never differ. It is not linked into the service binary.
package routecatalogue

import (
	"reflect"

	analyticshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/analytics/http"
	assetshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/http"
	audithttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/audit/http"
	auditrepositories "cosmicforge/logistics/services/fleet-partner-service/internal/features/audit/repositories"
	backgroundopshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/backgroundops/http"
	bulkimportshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/http"
	communicationshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/communications/http"
	compliancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/http"
	crmhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/http"
	dispatchhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/dispatch/http"
	documenthttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/documents/http"
	engagementhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/http"
	exportshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/http"
	financeopshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/http"
	fuelhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/http"
	governancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/http"
	inspectionshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/http"
	legalholdhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/legalhold/http"
	maintenancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/http"
	manifestshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/manifests/http"
	mkthttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/http"
	ordershttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/http"
	packageshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/http"
	privatehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/http"
	proofhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/http"
	recurringhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/recurringorders/http"
	retentionexecutionhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/retentionexecution/http"
	retentionpolicyhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/retentionpolicy/http"
	routeshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/http"
	safetyfeature "cosmicforge/logistics/services/fleet-partner-service/internal/features/safety"
	searchhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/search/http"
	securitysettingshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/securitysettings/http"
	cataloghttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/servicecatalog/http"
	shipmentshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/http"
	specializedhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/specialized/http"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	trackinghttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/http"
	warehousehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/http"
	workforcehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/http"
)

// Route class prefixes, as mounted by internal/app.
const (
	TenantPrefix          = "/fleet-partner/v1"
	InternalPrefix        = "/internal/fleet-partner/v1"
	OrganizationAPIPrefix = "/fleet-partner/integrations/v1"
)

// Route is one live route. Path is the full gin route template, exactly as
// c.FullPath() reports it and as internal/platform/riskregistry keys it.
// The metadata fields are copied from the feature manifest entry when the
// manifest declares them, and are zero otherwise.
type Route struct {
	Method, Path                                 string
	OperationID, Permission, AuthClass           string
	FeatureFlag, Security                        string
	IdempotencyRequired, ExpectedVersionRequired bool
	// Mounted is the path the route is actually served at when it differs
	// from Path (the riskregistry key). Only CRM's customer-token routes
	// differ today.
	Mounted string
}

// ServedPath is the path a client calls.
func (r Route) ServedPath() string {
	if r.Mounted != "" {
		return r.Mounted
	}
	return r.Path
}

// fromManifest copies the fields a manifest entry declares. Feature
// manifests use a dozen slightly different Route structs (keyed or
// positional, with or without OperationID/AuthClass/flags), so fields are
// read by name and any a struct lacks stays zero.
func fromManifest(prefix string, entry any) Route {
	value := reflect.ValueOf(entry)
	for value.Kind() == reflect.Pointer {
		value = value.Elem()
	}
	str := func(name string) string {
		field := value.FieldByName(name)
		if !field.IsValid() || field.Kind() != reflect.String {
			return ""
		}
		return field.String()
	}
	flag := func(name string) bool {
		field := value.FieldByName(name)
		return field.IsValid() && field.Kind() == reflect.Bool && field.Bool()
	}
	return Route{
		Method: str("Method"), Path: prefix + str("Path"),
		OperationID: str("OperationID"), Permission: str("Permission"), AuthClass: str("AuthClass"),
		FeatureFlag: str("FeatureFlag"), Security: str("Security"),
		IdempotencyRequired: flag("IdempotencyRequired"), ExpectedVersionRequired: flag("ExpectedVersionRequired"),
	}
}

// Manifested returns every route a feature manifest reports, prefixed.
func Manifested() []Route {
	var routes []Route
	add := func(prefix string, route any) {
		routes = append(routes, fromManifest(prefix, route))
	}

	auditH := audithttp.NewHandler((*auditrepositories.Repository)(nil), nil)
	for _, r := range auditH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	bgH := backgroundopshttp.NewHandler(nil, nil, nil)
	for _, r := range bgH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range backgroundopshttp.InternalRoutes() {
		add(InternalPrefix, r)
	}

	bulkH := bulkimportshttp.NewHandler(nil, nil, nil)
	for _, r := range bulkH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range bulkH.GenericTenantRoutes() {
		add(TenantPrefix, r)
	}

	// crmhttp.AllRoutes exists but flattens TenantRoutes/CustomerTokenRoutes/
	// InternalRoutes into one slice with no way to tell which prefix each
	// entry needs afterward, so the three lists are called directly here
	// instead, each tagged with its own correct prefix.
	crmCorporate := crmhttp.NewHandler(nil, nil)
	crmPublic := crmhttp.NewPublicHandler(nil, nil)
	crmInternal := crmhttp.NewInternalHandler(nil)
	for _, r := range crmCorporate.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range crmPublic.CustomerTokenRoutes() {
		// Unauthenticated customer-token surface: not organization-scoped,
		// not internal-HMAC either. riskregistry keys it under the corporate
		// prefix, but internal/app mounts it under crmhttp.CustomerTokenPrefix
		// (/fleet-partner/public/v1), which Mounted records.
		route := fromManifest(TenantPrefix, r)
		route.Mounted = crmhttp.CustomerTokenPrefix + r.Path
		routes = append(routes, route)
	}
	for _, r := range crmInternal.InternalRoutes() {
		add(InternalPrefix, r)
	}

	docH := documenthttp.NewHandler(nil, nil)
	for _, r := range docH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range documenthttp.InternalRoutes() {
		add(InternalPrefix, r)
	}

	exportsH := exportshttp.NewHandler(nil, nil, nil)
	for _, r := range exportsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	legalH := legalholdhttp.NewHandler(nil, nil)
	for _, r := range legalH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	manifestsH := manifestshttp.NewHandler(nil, nil, nil)
	for _, r := range manifestsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	ordersH := ordershttp.NewHandler(nil, nil)
	for _, r := range ordersH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	packagesH := packageshttp.NewHandler(nil, nil, nil)
	for _, r := range packagesH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	privateH := privatehttp.NewHandler(nil, nil, nil)
	for _, r := range privateH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range privateH.InternalRoutes() {
		add(InternalPrefix, r)
	}

	recurringH := recurringhttp.NewHandler(nil, nil, nil)
	for _, r := range recurringH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	retentionH := retentionpolicyhttp.NewHandler(nil, nil)
	for _, r := range retentionH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	retentionExecH := retentionexecutionhttp.NewHandler(nil, nil)
	for _, r := range retentionExecH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	searchH := searchhttp.NewHandler(nil, nil)
	for _, r := range searchH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	securityH := securitysettingshttp.NewHandler(nil, nil)
	for _, r := range securityH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	catalogH := cataloghttp.NewHandler(nil, nil)
	for _, r := range catalogH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	shipmentsH := shipmentshttp.NewHandler(nil, nil, nil)
	for _, r := range shipmentsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	// The 11 packages below were found, while building Section 28's
	// object-authorization registry, to be mounted for real in
	// internal/app/wiring.go's tenantScoped registrar (RegisterTenantRoutes
	// called directly on each) but ENTIRELY ABSENT from this enumeration --
	// meaning every one of their live routes had NO riskregistry rate-limit
	// classification and, before this fix, could have had no
	// object-authorization declaration either, invisible to both coverage
	// tests. Fixed here as the direct root cause, not a separate cleanup.
	assetsH := assetshttp.NewHandler(nil, nil, nil)
	for _, r := range assetsH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range inspectionshttp.NewHandler(nil, nil, nil).TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range maintenancehttp.NewHandler(nil, nil, nil).TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range fuelhttp.NewHandler(nil, nil, nil).TenantRoutes() {
		add(TenantPrefix, r)
	}

	complianceH := compliancehttp.NewHandler(nil, nil, nil)
	for _, r := range complianceH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	dispatchH := dispatchhttp.NewHandler(nil, nil, nil)
	for _, r := range dispatchH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	routesH := routeshttp.NewHandler(nil, nil, nil)
	for _, r := range routesH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	trackingH := trackinghttp.NewHandler(nil, nil)
	for _, r := range trackingH.TenantRoutes() {
		add(TenantPrefix, r)
	}
	for _, r := range trackingH.InternalRoutes() {
		add(InternalPrefix, r)
	}

	// finance.OperatorHandler has no Route-listing manifest at all (routes
	// are registered directly by group.METHOD calls, the same shape as the
	// 8 manifestless packages) -- its 13 tenant routes are declared in
	// manifestlessRoutes() below instead, permissions read directly from
	// each handler function's own h.gate(c, "...") call.

	proofH := proofhttp.NewHandler(nil, nil, nil)
	for _, r := range proofH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	specializedH := specializedhttp.NewHandler(nil, nil, nil)
	for _, r := range specializedH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	warehouseH := warehousehttp.NewHandler(nil, nil, nil)
	for _, r := range warehouseH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	workforceH := workforcehttp.NewHandler(nil, nil, nil)
	for _, r := range workforceH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	financeOpsH := financeopshttp.NewHandler(nil, nil, nil)
	for _, r := range financeOpsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	communicationsH := communicationshttp.NewHandler(nil, nil, nil)
	for _, r := range communicationsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	engagementH := engagementhttp.NewHandler(nil, nil, nil)
	for _, r := range engagementH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	analyticsH := analyticshttp.NewHandler(nil, nil, nil)
	for _, r := range analyticsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	governanceH := governancehttp.NewHandler(nil, nil, nil)
	for _, r := range governanceH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	for _, r := range synchronization.TenantRoutes() {
		add(TenantPrefix, r)
	}

	// safety's OperationsHandler is a SECOND, separate handler from the
	// already-covered references Handler (manifestlessRoutes' "safety"
	// entries) -- both are real, both are mounted
	// (safetyHandler.RegisterTenantRoutes AND
	// safetyOperationsHandler.RegisterTenantRoutes in wiring.go), and this
	// one was the other half of the same blind spot.
	safetyOpsH := safetyfeature.NewOperationsHandler(nil, nil, nil)
	for _, r := range safetyOpsH.TenantRoutes() {
		add(TenantPrefix, r)
	}

	// The corporate marketplace manifest (mkthttp.TenantRoutes, mounted by
	// marketplaceHandler.RegisterTenantRoutes in wiring.go) was never
	// enumerated here, so its routes -- offers, assignments, and since
	// Sections 11-12 the trip lifecycle projection -- escaped both registry
	// coverage tests. Enumerated from the live manifest so it cannot drift.
	for _, r := range mkthttp.TenantRoutes() {
		add(TenantPrefix, r)
	}

	return routes
}
