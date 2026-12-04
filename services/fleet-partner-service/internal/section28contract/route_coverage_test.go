// Package section28contract's route-coverage test enumerates every route
// each feature's own manifest ACTUALLY reports (calling the real
// TenantRoutes()/InternalRoutes()/etc. methods with nil-safe constructors,
// not a one-time regex extraction over the source text) and cross-checks it
// against internal/platform/riskregistry, so a route added to a manifest
// without a matching registry entry fails the build immediately.
//
// The first version of riskregistry.go was built by a one-time Python
// regex pass over every manifest.go file. That pass had two real, silently
// missed gaps this test exists specifically to catch a repeat of:
//  1. bulkimports/manifests/packages/privateoperations/recurringorders use
//     positional struct literals ({"GET", "/x", ...}) instead of keyed
//     ({Method: "GET", Path: "/x", ...}) -- a regex tuned for the keyed form
//     silently matched zero entries in five packages.
//  2. backgroundops's InternalRoutes() lives in internal.go, not
//     manifest.go -- a glob for manifest.go alone silently skipped it.
//
// Calling the real Go methods (which the Go compiler itself parses,
// regardless of literal style or which file a function lives in) is immune
// to both classes of gap.
package section28contract

import (
	"sort"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/riskregistry"
	"cosmicforge/logistics/services/fleet-partner-service/internal/routecatalogue"
)

type liveRoute struct {
	method, path string
	// permission is the manifest's own Route.Permission field, threaded
	// through unchanged -- empty for the handful of manifest routes that
	// carry no permission field at all (customer-token routes) and for
	// every route returned by manifestlessRoutes/staticPlatformRoutes
	// (those two return the zero value; internal/platform/objectauth
	// resolves the object-route subset of those from its own
	// manifestlessPermissions map, populated by reading each package's
	// real h.authorize(...) call sites directly, not guessed).
	permission string
}

// enumerateManifestBackedRoutes returns every route a feature manifest
// reports. The enumeration itself lives in internal/routecatalogue so the
// OpenAPI generator (docs/openapi/generate_core.go) and these contract tests
// read one route set; this function only adapts it.
func enumerateManifestBackedRoutes(t *testing.T) []liveRoute {
	t.Helper()
	var routes []liveRoute
	for _, r := range routecatalogue.Manifested() {
		routes = append(routes, liveRoute{method: r.Method, path: r.Path, permission: r.Permission})
	}
	return routes
}

// manifestlessRoutes are routes registered directly (group.METHOD calls, no
// manifest slice) by the packages that predate the manifest convention. The
// hand-maintained list lives in routecatalogue.Manifestless; permission stays
// empty here because internal/platform/objectauth resolves those from its own
// manifestlessPermissions map, read from each package's h.authorize(...) call
// sites.
func manifestlessRoutes() []liveRoute {
	var routes []liveRoute
	for _, r := range routecatalogue.Manifestless() {
		routes = append(routes, liveRoute{method: r.Method, path: r.Path})
	}
	return routes
}

// staticPlatformRoutes are mounted directly in internal/app/app.go, outside
// any feature's manifest.
func staticPlatformRoutes() []liveRoute {
	var routes []liveRoute
	for _, r := range routecatalogue.StaticPlatform() {
		routes = append(routes, liveRoute{method: r.Method, path: r.Path})
	}
	return routes
}

// TestRouteRiskRegistry_CoversEveryMountedRoute fails the moment a real,
// live route (enumerated from the feature packages' own manifest methods,
// not a stale copy) has no entry in riskregistry -- Section 28's "every
// mounted route must be classified... contract tests must fail when a route
// is unclassified" requirement.
func TestRouteRiskRegistry_CoversEveryMountedRoute(t *testing.T) {
	var live []liveRoute
	live = append(live, enumerateManifestBackedRoutes(t)...)
	live = append(live, manifestlessRoutes()...)
	live = append(live, staticPlatformRoutes()...)

	var missing []string
	seen := map[string]bool{}
	for _, r := range live {
		key := r.method + " " + r.path
		if seen[key] {
			continue
		}
		seen[key] = true
		if _, ok := riskregistry.Lookup(r.method, r.path); !ok {
			missing = append(missing, key)
		}
	}
	sort.Strings(missing)
	if len(missing) > 0 {
		t.Fatalf("%d live route(s) have no riskregistry classification:\n%s",
			len(missing), joinLines(missing))
	}
}

// TestRouteRiskRegistry_HasNoStaleEntries flags a registry entry that no
// longer corresponds to any live route (renamed/removed route) -- not a
// security gap the way a missing entry is, but a signal the registry needs
// regenerating.
func TestRouteRiskRegistry_HasNoStaleEntries(t *testing.T) {
	var live []liveRoute
	live = append(live, enumerateManifestBackedRoutes(t)...)
	live = append(live, manifestlessRoutes()...)
	live = append(live, staticPlatformRoutes()...)

	liveSet := map[string]bool{}
	for _, r := range live {
		liveSet[r.method+" "+r.path] = true
	}

	var stale []string
	for _, e := range riskregistry.All() {
		key := e.Method + " " + e.Path
		if !liveSet[key] {
			stale = append(stale, key)
		}
	}
	sort.Strings(stale)
	if len(stale) > 0 {
		t.Logf("%d riskregistry entries no longer correspond to a live route (informational, not a failure):\n%s",
			len(stale), joinLines(stale))
	}
}

// TestRiskRegistry_EveryEntryIsAValidClass proves the registry itself never
// contains a typo'd or otherwise unrecognized risk class string.
func TestRiskRegistry_EveryEntryIsAValidClass(t *testing.T) {
	for _, e := range riskregistry.All() {
		validClasses := map[string]bool{
			"LOW": true, "STANDARD": true, "SENSITIVE": true, "HIGH_RISK": true, "INTERNAL_SERVICE": true,
		}
		if !validClasses[e.RiskClass] {
			t.Errorf("%s %s has unrecognized risk class %q", e.Method, e.Path, e.RiskClass)
		}
	}
}

func joinLines(lines []string) string {
	out := ""
	for _, l := range lines {
		out += "  " + l + "\n"
	}
	return out
}
