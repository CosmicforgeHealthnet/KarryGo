package bridge

import (
	"fmt"
	"sort"
	"strings"

	contract "cosmicforge/logistics/services/admin-backoffice-service/docs/openapi"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/clients"
	"cosmicforge/logistics/shared/go/admincase"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminmedia"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminread"
	"cosmicforge/logistics/shared/go/analyticsadmin"
	"cosmicforge/logistics/shared/go/customerreview"
)

// PolicyBinding is what the signed access policy rule enabling one
// capability must name: the owning service and the source contract the
// Bridge (and the owner) check it against. Policies no longer carry role
// rules; HQ decides who may act through the asserted permissions.
type PolicyBinding struct {
	Capability, Owner, SourceContract string
}

// AnalyticsLineageField selects the lineage suffix analytics source contracts
// are signed with (see analyticsadmin.Report.ValidSourceContract).
const AnalyticsLineageField = "provider_id"

// PolicyBindings lists every capability the Bridge authorizes through a signed
// access policy, with the owner and contract its rule must name. It mirrors
// the checks in ServeHTTP so a generated policy enables exactly those routes.
func PolicyBindings() ([]PolicyBinding, error) {
	seen := map[string]PolicyBinding{}
	var conflict error
	add := func(capability, owner, contract string) {
		next := PolicyBinding{capability, owner, contract}
		if prior, ok := seen[capability]; ok && prior != next && conflict == nil {
			conflict = fmt.Errorf("capability %s is bound to both %s/%s and %s/%s", capability, prior.Owner, prior.SourceContract, owner, contract)
		}
		seen[capability] = next
	}
	add(adminread.TaxiPermission, "driver-taxi-service", "taxi.corporate-rides.v1")
	for _, profile := range adminowner.Profiles() {
		for _, d := range profile.Definitions {
			add(d.Capability, profile.Owner, d.SourceContract)
		}
	}
	add(customerreview.RequestCapability, customerreview.Owner, customerreview.Contract)
	add(customerreview.ReadCapability, customerreview.Owner, customerreview.StateContract)
	add(customerreview.WorkItemCapability, customerreview.Owner, customerreview.WorkItemContract)
	add(customerreview.WorkItemReadCapability, customerreview.Owner, customerreview.WorkItemContract)
	for _, spec := range admincommand.Specs() {
		for _, capability := range []string{spec.Capability, spec.ReadCapability, spec.ApproveCapability} {
			add(capability, spec.Owner, spec.Contract)
		}
	}
	add(adminmedia.Permission, "media-file-service", adminmedia.Contract)
	for _, c := range admincase.Specs() {
		add(c.Permission, c.Owner, c.SourceContract)
	}
	for _, report := range analyticsadmin.Reports() {
		add(report.Permission, "analytics-service", report.Contract+":"+AnalyticsLineageField)
	}
	if success, ok := seen[analyticsadmin.MissionSuccessPermission]; ok {
		add(analyticsadmin.MissionRatePermission, "analytics-service", analyticsadmin.MissionRateSourceContract(success.SourceContract))
	}
	for _, c := range pricingCapabilities() {
		add(c, clients.PricingOwner, "pricing.admin.v1")
	}
	for id, route := range hqRoutes {
		if approvalMovedToHQ(id) {
			continue
		}
		add(hqPermission(id), route.Owner, route.Contract)
	}
	out := make([]PolicyBinding, 0, len(seen))
	for _, b := range seen {
		out = append(out, b)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Capability < out[j].Capability })
	return out, conflict
}

// MediaSourceCapabilities are the case permissions a media disclosure may name.
func MediaSourceCapabilities() []string {
	set := map[string]bool{}
	var out []string
	for _, c := range admincase.Specs() {
		if !set[c.Permission] {
			set[c.Permission] = true
			out = append(out, c.Permission)
		}
	}
	sort.Strings(out)
	return out
}

// pricingCapabilities are the distinct pricing permissions in the pinned matrix.
func pricingCapabilities() []string {
	set := map[string]bool{}
	for _, c := range contract.Matrix() {
		if strings.HasPrefix(c.ID, "pricing.") {
			set[c.Permission] = true
		}
	}
	out := make([]string, 0, len(set))
	for p := range set {
		out = append(out, p)
	}
	sort.Strings(out)
	return out
}
