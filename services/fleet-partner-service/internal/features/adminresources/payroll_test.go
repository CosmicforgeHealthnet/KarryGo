package adminresources

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/adminowner"
	fixture "cosmicforge/logistics/shared/go/adminowner/testfixture"
)

// Payroll runs and entries are read from Fleet's own payroll tables, bound
// to the owning organization, with minor-unit totals only: the item
// breakdown and wallet/export references never leave Fleet.
func TestFleetPayrollRunAndEntryReadsAreOwnerBackedAndMinimized(t *testing.T) {
	db := fixture.Database(t, "../../../migrations")
	ctx := context.Background()
	for _, statement := range []string{
		`INSERT INTO fleet_partner_organizations(id,legal_name,registration_number,country_code,timezone,default_currency,status) VALUES('org_payroll','Payroll Co','RC-PAYROLL','NG','Africa/Lagos','NGN','ACTIVE')`,
		`INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status) VALUES('mem_payroll','org_payroll','driver-dispatch-delivery-service','DISPATCH','pro_payroll','EXISTING_PROVIDER_LINKED','ACTIVE')`,
		`INSERT INTO fleet_partner_payroll_periods(id,organization_id,period_start,period_end,currency,status,calculation_version,wallet_operation_reference,export_reference,created_by) VALUES('pay_run','org_payroll','2026-11-01','2026-11-30','NGN','CALCULATED',2,'SECRET_WALLET_OP','SECRET_EXPORT','usr_1')`,
		`INSERT INTO fleet_partner_payroll_entries(id,organization_id,payroll_period_id,membership_id,currency,calculation_version,gross_minor,deduction_minor,net_minor,breakdown) VALUES('pay_entry','org_payroll','pay_run','mem_payroll','NGN',2,500000,20000,480000,'[{"reasonCode":"SECRET_BREAKDOWN"}]')`,
	} {
		if _, err := db.Exec(ctx, statement); err != nil {
			t.Fatal(err)
		}
	}
	tx, err := db.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	source := Source()
	for kind, id := range map[string]string{"payroll-runs": "pay_run", "payroll-entries": "pay_entry"} {
		binding, err := source.Binding(ctx, tx, kind, id)
		if err != nil || binding.Canonical.Organization != "org_payroll" || binding.Canonical.Tenant != "org_payroll" {
			t.Fatal(kind, "binding", err, binding)
		}
		resource, err := source.Read(ctx, tx, kind, id, false)
		if err != nil {
			t.Fatal(kind, err)
		}
		if err := adminowner.ValidateResource(resource, source.Specs[kind].Definition); err != nil {
			t.Fatal(kind, err)
		}
		raw, _ := json.Marshal(resource)
		for _, forbidden := range []string{"SECRET_WALLET_OP", "SECRET_EXPORT", "SECRET_BREAKDOWN"} {
			if strings.Contains(string(raw), forbidden) {
				t.Fatalf("%s disclosed %s: %s", kind, forbidden, raw)
			}
		}
		if kind == "payroll-entries" {
			for _, c := range resource.Counters {
				if c.Name == "net_minor" && (c.Value == nil || *c.Value != 480000) {
					t.Fatal("net_minor", c.Value)
				}
			}
		}
	}
}
