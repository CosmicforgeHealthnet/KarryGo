package section30contract

import (
	"context"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"testing"
)

// The latest migrations, newest first. Each down file is exercised in
// reverse order and must remove exactly what its up file added; re-applying
// must restore it:
//   - 000150 (X1) work-order part reservations (spec 57.5)
//   - 000149 (X1) stored order spec_status (spec 58.5)
//   - 000148 (X1) asset DRAFT / PENDING_VERIFICATION (spec 58.7)
//   - 000107 driver_chat.use for chatting with and calling drivers
//   - 000106 support-case message submission ledger and support.manage
//   - 000105 security.manage for organization staff-session management
//     (spec 59.10; sessions stay in the auth feature's table)
//   - 000104 privacy requests (Sections 28.5/56)
//   - 000103 report runs, recommendations, model registry and automation
//   - 000102 operational exceptions and notification preferences
//   - 000101 payroll calculation hash, cost allocations, profitability snapshots
//   - 000100 warehouse receipts, leased tasks, waves, packing, gate events
//   - 000099 owner grants for the operating-mode permissions
//   - 000098 TAXI as a restriction propagation authority
//   - 000097 payment source reference on completed work and settlement
//     instructions
//   - 000096 managed settlement delivery columns, per-record temperature replay
//   - 000165-000169 (W7) Section 61 delivery, job-type controls, fuel
//     anomaly flags, wallet projection types, analytics snapshots
//   - 000095 provider association read-back columns on provisioning sagas
//   - 000094 provider invitation resend counters
//   - 000093 custody subjects, incident investigations, compliance checks
//   - 000092 rescue cases and the asset lifecycle tables
//   - 000091 sales leads
//   - 000090 approval policy versions, delegations, cost centres, teams,
//     operating locations
//   - 000089 shift templates and training enrolments
//   - 000088 publishes company activation policy version 2 and archives
//     version 1; rolling back restores version 1 and re-applying restores 2.
//   - 000087 backfills an active Head Office branch for every company without
//     one; rolling it back keeps the branches (other records may reference
//     them) and re-applying it never duplicates them.
func TestMigrationReplay_LatestMigrationRollbackAndReapply(t *testing.T) {
	if replayMigrationTip(t) != "000151_proof_evidence_supersession" {
		t.Fatal("review latest migration retention assertions")
	}
	pool := isolatedTestDatabase(t, "fleet_partner_onboarding_tip")
	ctx := context.Background()
	if err := database.ApplyMigrations(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	// A marker is a table, a column, or -- with check set -- a CHECK
	// constraint on the table whose definition contains check, or -- with
	// grant set -- the owner role holding that permission (table names the
	// role-permission table for the failure message).
	type marker struct{ migration, table, column, check, grant string }
	markers := []marker{
		// X5 marker.
		{"000151", "fleet_partner_proof_records", "supersedes_proof_record_id", "", ""},
		// X1 markers, newest first.
		{"000150", "fleet_partner_work_order_part_reservations", "", "", ""},
		{"000149", "fleet_partner_private_orders", "spec_status", "", ""},
		{"000148", "fleet_partner_assets", "", "PENDING_VERIFICATION", ""},
		// X4 markers, newest first.
		{"000147", "fleet_partner_realtime_audiences", "", "", ""},
		{"000146", "fleet_partner_provider_availability_projections", "", "", ""},
		// X2 markers, newest first.
		{"000145", "fleet_partner_corporate_identities", "email_bidx", "", ""},
		{"000144", "fleet_partner_tax_periods", "", "", ""},
		{"000143", "fleet_partner_dead_letter_messages", "", "EVENT_DELIVERY", ""},
		// W1-W8 markers, newest first.
		{"000142", "fleet_partner_admin_investigation_history", "", "RESTRICT_ORGANIZATION", ""},
		{"000141", "fleet_partner_analytics_snapshots", "", "", ""},
		{"000140", "fleet_partner_finance_projections", "", "WALLET_ENTRY", ""},
		{"000139", "fleet_partner_fuel_anomaly_flags", "", "", ""},
		{"000138", "fleet_partner_job_type_controls", "", "", ""},
		{"000137", "fleet_partner_event_deliveries", "", "", ""},
		{"000136", "fleet_partner_organization_provider_memberships", "personal_data_minimised_at", "", ""},
		{"000135", "fleet_partner_workforce_restricted_notes", "", "", ""},
		{"000134", "fleet_partner_security_events", "", "", ""},
		{"000133", "fleet_partner_audit_records", "outcome", "", ""},
		{"000132", "fleet_partner_idempotency_keys", "resource_type", "", ""},
		{"000131", "fleet_partner_contract_amendments", "", "", ""},
		{"000130", "fleet_partner_inventory_item_definitions", "", "", ""},
		{"000129", "fleet_partner_inspection_item_records", "", "", ""},
		{"000128", "fleet_partner_provider_allocation_instructions", "cancelled_by", "", ""},
		{"000127", "fleet_partner_dead_letter_messages", "", "", ""},
		{"000126", "fleet_partner_provider_subwallet_projections", "", "", ""},
		{"000125", "fleet_partner_budget_lines", "", "", ""},
		{"000124", "fleet_partner_provider_statements", "", "", ""},
		{"000123", "fleet_partner_payroll_entries", "", "", ""},
		{"000122", "fleet_partner_receivable_ledger_entries", "", "", ""},
		{"000121", "fleet_partner_inventory_lots", "", "", ""},
		{"000120", "fleet_partner_work_order_tasks", "", "", ""},
		{"000119", "fleet_partner_route_assignments", "", "", ""},
		{"000118", "fleet_partner_provider_decline_events", "", "", ""},
		{"000117", "fleet_partner_provider_branch_assignments", "", "", ""},
		{"000116", "fleet_partner_warehouse_receipt_status_history", "", "", ""},
		{"000115", "fleet_partner_shipments", "", "RETURNED", ""},
		{"000114", "fleet_partner_private_orders", "", "EXECUTION_REQUESTED", ""},
		{"000113", "fleet_partner_organization_provider_memberships", "unavailable_reason", "", ""},
		{"000112", "fleet_partner_inspections", "", "FAIL_CRITICAL", ""},
		{"000111", "fleet_partner_work_orders", "estimated_cost_minor", "", ""},
		{"000110", "fleet_partner_invoice_status_history", "", "", ""},
		{"000109", "fleet_partner_asset_reservations", "", "", ""},
		{"000108", "fleet_partner_organizations", "", "CLOSURE_PENDING", ""},
		// Shared-branch marker (communication-service chat permission).
		{"000107", "fleet_partner_role_permissions", "", "", "driver_chat.use"},
		{"000106", "fleet_partner_support_case_messages", "", "", ""},
		{"000105", "fleet_partner_role_permissions", "", "", "security.manage"},
		{"000104", "fleet_partner_privacy_requests", "", "", ""},
		{"000103", "fleet_partner_automation_executions", "", "", ""},
		{"000102", "fleet_partner_operational_exceptions", "", "", ""},
		{"000101", "fleet_partner_payroll_periods", "calculation_hash", "", ""},
		{"000100", "fleet_partner_warehouse_receipts", "", "", ""},
		{"000099", "fleet_partner_role_permissions", "", "", "fleet_partner_foundation.manage"},
		{"000098", "fleet_partner_restriction_operations", "", "TAXI", ""},
		{"000097", "fleet_partner_managed_work_settlement_instructions", "payment_source_reference", "", ""},
		{"000096", "fleet_partner_managed_work_settlement_instructions", "wallet_posting_operation_id", "", ""},
		{"000095", "fleet_partner_provider_provisioning_sagas", "association_id", "", ""},
		{"000094", "fleet_partner_provider_invitations", "resend_count", "", ""},
		{"000093", "fleet_partner_incident_investigations", "", "", ""},
		{"000092", "fleet_partner_rescue_cases", "", "", ""},
		{"000091", "fleet_partner_sales_leads", "", "", ""},
		{"000090", "fleet_partner_cost_centres", "", "", ""},
		{"000089", "fleet_partner_shift_templates", "", "", ""},
	}
	present := func(m marker) bool {
		t.Helper()
		var n int
		query := `SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = $1`
		args := []any{m.table}
		switch {
		case m.grant != "":
			query = `SELECT count(*) FROM fleet_partner_role_permissions WHERE role_id = 'rol_system_owner' AND permission_code = $1`
			args = []any{m.grant}
		case m.check != "":
			query = `SELECT count(*) FROM pg_constraint WHERE conrelid = to_regclass($1::text) AND contype = 'c' AND pg_get_constraintdef(oid) LIKE '%' || $2 || '%'`
			args = append(args, m.check)
		case m.column != "":
			query = `SELECT count(*) FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = $1 AND column_name = $2`
			args = append(args, m.column)
		}
		if err := pool.QueryRow(ctx, query, args...).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n == 1
	}
	for _, m := range markers {
		if !present(m) {
			t.Fatalf("%s marker %s.%s missing after apply", m.migration, m.table, m.column)
		}
	}
	for _, m := range markers {
		if err := database.RollbackLastMigration(ctx, pool, migrationsDir); err != nil {
			t.Fatalf("rollback %s: %v", m.migration, err)
		}
		if present(m) {
			t.Fatalf("%s marker %s.%s survived its rollback", m.migration, m.table, m.column)
		}
	}
	activePolicy := func() string {
		t.Helper()
		var id string
		if err := pool.QueryRow(ctx, `SELECT id FROM fleet_partner_eligibility_policies WHERE organization_id IS NULL AND policy_key='COMPANY_ACTIVATION' AND status='ACTIVE'`).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	if got := activePolicy(); got != "elp_default_company_activation_v2" {
		t.Fatalf("active policy after apply: %s", got)
	}
	if err := database.RollbackLastMigration(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	if got := activePolicy(); got != "elp_default_company_activation" {
		t.Fatalf("active policy after rollback: %s", got)
	}
	if err := database.RollbackLastMigration(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	for _, statement := range []string{
		`INSERT INTO fleet_partner_organizations(id,legal_name,registration_number,country_code,timezone,default_currency,status,organization_type) VALUES('org_no_branch','No Branch','RC-NB','NG','Africa/Lagos','NGN','UNDER_REVIEW','PRIVATE_LIMITED')`,
		`INSERT INTO fleet_partner_organizations(id,legal_name,registration_number,country_code,timezone,default_currency,status,organization_type) VALUES('org_has_branch','Has Branch','RC-HB','NG','Africa/Lagos','NGN','DRAFT','PRIVATE_LIMITED')`,
		`INSERT INTO fleet_partner_branches(id,organization_id,code,name,timezone) VALUES('brn_existing','org_has_branch','IKJ','Ikeja','Africa/Lagos')`,
	} {
		if _, err := pool.Exec(ctx, statement); err != nil {
			t.Fatal(err)
		}
	}
	if err := database.ApplyMigrations(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	for _, m := range markers {
		if !present(m) {
			t.Fatalf("%s marker %s.%s missing after re-apply", m.migration, m.table, m.column)
		}
	}
	branches := func(org string) (count int, headOffice int) {
		t.Helper()
		if err := pool.QueryRow(ctx, `SELECT count(*), count(*) FILTER (WHERE code='HQ' AND name='Head Office' AND status='ACTIVE' AND timezone='Africa/Lagos') FROM fleet_partner_branches WHERE organization_id=$1`, org).Scan(&count, &headOffice); err != nil {
			t.Fatal(err)
		}
		return
	}
	if count, hq := branches("org_no_branch"); count != 1 || hq != 1 {
		t.Fatalf("backfill: %d branches, %d head office", count, hq)
	}
	if count, hq := branches("org_has_branch"); count != 1 || hq != 0 {
		t.Fatalf("company with a branch was changed: %d branches, %d head office", count, hq)
	}
	if err := database.RollbackLastMigration(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	if count, _ := branches("org_no_branch"); count != 1 {
		t.Fatalf("rollback removed the head office: %d", count)
	}
	if err := database.ApplyMigrations(ctx, pool, migrationsDir); err != nil {
		t.Fatal(err)
	}
	if count, _ := branches("org_no_branch"); count != 1 {
		t.Fatalf("reapply duplicated the head office: %d", count)
	}
	if got := activePolicy(); got != "elp_default_company_activation_v2" {
		t.Fatalf("active policy after reapply: %s", got)
	}
}
