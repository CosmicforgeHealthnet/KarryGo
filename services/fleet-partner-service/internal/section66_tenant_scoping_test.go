package internal_test

// Section 66 TEN-003 (repository scoping). Every SQL statement under
// internal/features that reads or writes a tenant table (a table whose
// migrations give it an organization_id column) must filter or set
// organization_id, and every exported repository method that runs such a
// statement must receive the organization from its caller (an organization
// id parameter, a tenant.Context/tenant.Query, or a model whose
// OrganizationID it writes) instead of deriving scope from nothing.
//
// The scan is static: go/parser reads every non-test Go file under
// internal/features, folds string constants and concatenations into the SQL
// text each function can run, and checks each statement on its own. A
// statement that is deliberately platform-wide (a worker that claims due
// work across tenants, a lookup by a globally unique hashed token, a child
// row addressed through an already tenant-checked parent in the same
// function, ...) must be listed in tenantScopingAllowlist with the reason.
// The allowlist is checked both ways: an entry that no longer matches a
// statement fails the test too, so it cannot silently grow stale.

import (
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"testing"
)

var (
	createTableRE  = regexp.MustCompile(`(?is)CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(fleet_partner_\w+)\s*\((.*?)\n\);`)
	addOrgColumnRE = regexp.MustCompile(`(?is)ALTER\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:ONLY\s+)?(fleet_partner_\w+)\s+[^;]*?ADD\s+COLUMN\s+(?:IF\s+NOT\s+EXISTS\s+)?organization_id\b`)
	statementRE    = regexp.MustCompile(`(?i)\b(SELECT|INSERT|UPDATE|DELETE)\b`)
	tableRefRE     = regexp.MustCompile(`(?i)\b(FROM|JOIN|UPDATE|INTO)\s+(fleet_partner_\w+)`)
	// orgFilterRE matches organization_id used as a predicate (equality,
	// IN/ANY list) bound to a parameter or a subquery; merely selecting the
	// column, or joining two tables on it, does not scope a statement.
	orgFilterRE  = regexp.MustCompile(`(?i)(\borganization_id\s*(=|<>|IS\s+NOT\s+DISTINCT\s+FROM)\s*(\$\d|ANY\s*\(\s*\$|\(\s*SELECT)|\borganization_id\s+IN\s*\(\s*(\$|SELECT)|\$\d+\s*=\s*(\w+\.)?organization_id\b)`)
	insertColsRE = regexp.MustCompile(`(?is)INSERT\s+INTO\s+fleet_partner_\w+\s*\(([^)]*)\)`)
	orgColumnRE  = regexp.MustCompile(`(?i)\borganization_id\b`)
)

// scopedByOrganization reports whether a statement filters by, or writes,
// organization_id.
func scopedByOrganization(text string) bool {
	if orgFilterRE.MatchString(text) {
		return true
	}
	for _, m := range insertColsRE.FindAllStringSubmatch(text, -1) {
		if orgColumnRE.MatchString(m[1]) {
			return true
		}
	}
	return false
}

// tenantTables returns every table the migrations give an organization_id.
func tenantTables(t *testing.T) map[string]bool {
	t.Helper()
	files, err := filepath.Glob(filepath.Join(serviceRoot, "migrations", "*.up.sql"))
	if err != nil || len(files) == 0 {
		t.Fatalf("no migrations found: %v", err)
	}
	out := map[string]bool{}
	for _, file := range files {
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		text := strings.ReplaceAll(string(raw), "\r\n", "\n")
		for _, m := range createTableRE.FindAllStringSubmatch(text, -1) {
			if regexp.MustCompile(`(?m)^\s*organization_id\s`).MatchString(m[2]) {
				out[strings.ToLower(m[1])] = true
			}
		}
		for _, m := range addOrgColumnRE.FindAllStringSubmatch(text, -1) {
			out[strings.ToLower(m[1])] = true
		}
	}
	return out
}

// foldString evaluates a string expression built from literals, constants
// and "+". Unknown operands (a variable, a function call) fold to a
// placeholder so the rest of the statement is still checked.
func foldString(expr ast.Expr, consts map[string]string) (string, bool) {
	switch e := expr.(type) {
	case *ast.BasicLit:
		if e.Kind != token.STRING {
			return "", false
		}
		s, err := strconv.Unquote(e.Value)
		if err != nil {
			return "", false
		}
		return s, true
	case *ast.Ident:
		if v, ok := consts[e.Name]; ok {
			return v, true
		}
		return " ? ", false
	case *ast.ParenExpr:
		return foldString(e.X, consts)
	case *ast.BinaryExpr:
		if e.Op != token.ADD {
			return "", false
		}
		left, lok := foldString(e.X, consts)
		right, rok := foldString(e.Y, consts)
		if !lok && !rok {
			return "", false
		}
		return left + right, true
	}
	return " ? ", false
}

type sqlStatement struct {
	file, function string
	text           string
	tables         []string
	// dynamicScoped: the statement splices a predicate list built at run
	// time (" ? " placeholder or a %s verb) and the same function builds an
	// organization_id predicate for it, e.g. conds := []string{"organization_id = $1"}.
	dynamicScoped bool
}

// scoped reports whether the statement is organization-scoped.
func (s sqlStatement) scoped() bool {
	return s.dynamicScoped || scopedByOrganization(s.text)
}

func (s sqlStatement) key(table string) string {
	return s.file + ":" + s.function + ":" + table
}

// collectStatements returns every SQL statement text reachable in file,
// attributed to its enclosing function (or "<package>" for package-level
// constants and variables).
func collectStatements(t *testing.T, path string, consts map[string]string, tables map[string]bool) []sqlStatement {
	t.Helper()
	fset := token.NewFileSet()
	parsed, err := parser.ParseFile(fset, path, nil, 0)
	if err != nil {
		t.Fatalf("parse %s: %v", path, err)
	}
	rel, _ := filepath.Rel(serviceRoot, path)
	rel = filepath.ToSlash(rel)
	var out []sqlStatement
	visit := func(function string, root ast.Node) {
		start := len(out)
		predicateBuilt := false
		ast.Inspect(root, func(n ast.Node) bool {
			if lit, ok := n.(*ast.BasicLit); ok && lit.Kind == token.STRING {
				if raw, err := strconv.Unquote(lit.Value); err == nil && orgFilterRE.MatchString(raw) && !statementRE.MatchString(raw) {
					predicateBuilt = true
				}
			}
			return true
		})
		defer func() {
			if !predicateBuilt {
				return
			}
			for i := start; i < len(out); i++ {
				if strings.Contains(out[i].text, " ? ") || strings.Contains(out[i].text, "%s") {
					out[i].dynamicScoped = true
				}
			}
		}()
		ast.Inspect(root, func(n ast.Node) bool {
			expr, ok := n.(ast.Expr)
			if !ok {
				return true
			}
			switch expr.(type) {
			case *ast.BasicLit, *ast.BinaryExpr:
			default:
				return true
			}
			text, ok := foldString(expr, consts)
			if !ok || !statementRE.MatchString(text) {
				return true
			}
			var touched []string
			for _, m := range tableRefRE.FindAllStringSubmatch(text, -1) {
				if name := strings.ToLower(m[2]); tables[name] {
					touched = append(touched, name)
				}
			}
			if len(touched) > 0 {
				out = append(out, sqlStatement{file: rel, function: function, text: text, tables: touched})
			}
			return false // the folded expression already covers its operands
		})
	}
	for _, decl := range parsed.Decls {
		switch d := decl.(type) {
		case *ast.FuncDecl:
			if d.Body == nil {
				continue
			}
			name := d.Name.Name
			if d.Recv != nil && len(d.Recv.List) > 0 {
				name = receiverName(d.Recv.List[0].Type) + "." + name
			}
			visit(name, d.Body)
		case *ast.GenDecl:
			visit("<package>", d)
		}
	}
	return out
}

func receiverName(expr ast.Expr) string {
	switch e := expr.(type) {
	case *ast.StarExpr:
		return receiverName(e.X)
	case *ast.Ident:
		return e.Name
	case *ast.IndexExpr:
		return receiverName(e.X)
	}
	return "?"
}

// packageStringConsts folds every package-level string constant of a
// package directory so SQL fragments shared through constants are checked.
func packageStringConsts(t *testing.T, dir string) map[string]string {
	t.Helper()
	consts := map[string]string{}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var specs []*ast.ValueSpec
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".go") || strings.HasSuffix(entry.Name(), "_test.go") {
			continue
		}
		parsed, err := parser.ParseFile(token.NewFileSet(), filepath.Join(dir, entry.Name()), nil, 0)
		if err != nil {
			t.Fatalf("parse %s: %v", entry.Name(), err)
		}
		for _, decl := range parsed.Decls {
			gen, ok := decl.(*ast.GenDecl)
			if !ok || (gen.Tok != token.CONST && gen.Tok != token.VAR) {
				continue
			}
			for _, spec := range gen.Specs {
				if v, ok := spec.(*ast.ValueSpec); ok {
					specs = append(specs, v)
				}
			}
		}
	}
	// Constants may reference each other; fold until nothing changes.
	for pass := 0; pass < 5; pass++ {
		for _, spec := range specs {
			for i, name := range spec.Names {
				if i >= len(spec.Values) {
					continue
				}
				if text, ok := foldString(spec.Values[i], consts); ok && !strings.Contains(text, " ? ") {
					consts[name.Name] = text
				}
			}
		}
	}
	return consts
}

// featureGoDirs returns every directory under internal/features holding
// non-test Go files.
func featureGoDirs(t *testing.T) []string {
	t.Helper()
	seen := map[string]bool{}
	for _, file := range collectGoFiles(t, filepath.Join(serviceRoot, "internal", "features"), false) {
		seen[filepath.Dir(file)] = true
	}
	var dirs []string
	for dir := range seen {
		dirs = append(dirs, dir)
	}
	sort.Strings(dirs)
	return dirs
}

func TestSection66_TEN003_EveryTenantTableStatementIsOrganizationScoped(t *testing.T) {
	tables := tenantTables(t)
	if len(tables) < 50 || !tables["fleet_partner_branches"] {
		t.Fatalf("tenant table discovery looks broken: %d tables", len(tables))
	}
	used := map[string]bool{}
	var violations []string
	statements := 0
	for _, dir := range featureGoDirs(t) {
		consts := packageStringConsts(t, dir)
		entries, _ := os.ReadDir(dir)
		for _, entry := range entries {
			if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".go") || strings.HasSuffix(entry.Name(), "_test.go") {
				continue
			}
			for _, stmt := range collectStatements(t, filepath.Join(dir, entry.Name()), consts, tables) {
				statements++
				if stmt.scoped() {
					continue
				}
				for _, table := range stmt.tables {
					key := stmt.key(table)
					if _, ok := tenantScopingAllowlist[key]; ok {
						used[key] = true
						continue
					}
					violations = append(violations, key)
				}
			}
		}
	}
	if statements < 500 {
		t.Fatalf("only %d tenant-table statements found; the scanner is not reading the repositories", statements)
	}
	sort.Strings(violations)
	violations = dedupe(violations)
	for _, v := range violations {
		t.Errorf("unscoped tenant-table statement (add organization_id or allowlist with a reason): %s", v)
	}
	var stale []string
	for key := range tenantScopingAllowlist {
		if !used[key] {
			stale = append(stale, key)
		}
	}
	sort.Strings(stale)
	for _, key := range stale {
		t.Errorf("allowlist entry no longer matches an unscoped statement, remove it: %s", key)
	}
}

func dedupe(in []string) []string {
	var out []string
	for i, v := range in {
		if i == 0 || in[i-1] != v {
			out = append(out, v)
		}
	}
	return out
}

// TestSection66_TEN003_ExportedRepositoryMethodsTakeTheOrganization proves the
// signature half of TEN-003: an exported method in a repositories package
// that runs an organization-scoped statement receives the organization from
// its caller.
func TestSection66_TEN003_ExportedRepositoryMethodsTakeTheOrganization(t *testing.T) {
	tables := tenantTables(t)
	var violations []string
	checked := 0
	for _, dir := range featureGoDirs(t) {
		if filepath.Base(dir) != "repositories" {
			continue
		}
		consts := packageStringConsts(t, dir)
		entries, _ := os.ReadDir(dir)
		for _, entry := range entries {
			if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".go") || strings.HasSuffix(entry.Name(), "_test.go") {
				continue
			}
			path := filepath.Join(dir, entry.Name())
			fset := token.NewFileSet()
			parsed, err := parser.ParseFile(fset, path, nil, 0)
			if err != nil {
				t.Fatal(err)
			}
			rel, _ := filepath.Rel(serviceRoot, path)
			rel = filepath.ToSlash(rel)
			scopedFuncs := map[string]bool{}
			for _, stmt := range collectStatements(t, path, consts, tables) {
				if stmt.scoped() {
					scopedFuncs[stmt.function] = true
				}
			}
			for _, decl := range parsed.Decls {
				fn, ok := decl.(*ast.FuncDecl)
				if !ok || fn.Recv == nil || !fn.Name.IsExported() || fn.Body == nil {
					continue
				}
				name := receiverName(fn.Recv.List[0].Type) + "." + fn.Name.Name
				if !scopedFuncs[name] {
					continue
				}
				checked++
				if receivesOrganization(fn) {
					continue
				}
				key := rel + ":" + name
				if _, ok := repositorySignatureAllowlist[key]; ok {
					continue
				}
				violations = append(violations, key)
			}
		}
	}
	if checked < 300 {
		t.Fatalf("only %d scoped repository methods checked; the scanner is not reading the repositories", checked)
	}
	sort.Strings(violations)
	for _, v := range violations {
		t.Errorf("exported repository method scopes by organization_id but does not receive the organization: %s", v)
	}
}

// receivesOrganization reports whether the method's caller supplies the
// tenant: a parameter named like an organization id, a tenant.Context or
// tenant.Query (or a type carrying "Tenant"/"Scope" in its name), or a
// struct parameter whose OrganizationID the method reads.
func receivesOrganization(fn *ast.FuncDecl) bool {
	readsOrganizationField := false
	ast.Inspect(fn.Body, func(n ast.Node) bool {
		if sel, ok := n.(*ast.SelectorExpr); ok && sel.Sel.Name == "OrganizationID" {
			readsOrganizationField = true
		}
		return true
	})
	for _, field := range fn.Type.Params.List {
		typeText := strings.ToLower(exprText(field.Type))
		if strings.Contains(typeText, "tenant.") || strings.Contains(typeText, "scope") {
			return true
		}
		for _, name := range field.Names {
			lower := strings.ToLower(name.Name)
			if strings.Contains(lower, "organization") || lower == "org" || lower == "orgid" || strings.HasPrefix(lower, "tenant") || lower == "scope" {
				return true
			}
		}
		if readsOrganizationField && (strings.HasPrefix(typeText, "*") || strings.Contains(typeText, "models.") || strings.Contains(typeText, ".")) {
			return true
		}
	}
	return false
}

func exprText(expr ast.Expr) string {
	switch e := expr.(type) {
	case *ast.Ident:
		return e.Name
	case *ast.StarExpr:
		return "*" + exprText(e.X)
	case *ast.SelectorExpr:
		return exprText(e.X) + "." + e.Sel.Name
	case *ast.ArrayType:
		return "[]" + exprText(e.Elt)
	case *ast.Ellipsis:
		return "..." + exprText(e.Elt)
	case *ast.MapType:
		return "map[" + exprText(e.Key) + "]" + exprText(e.Value)
	}
	return fmt.Sprintf("%T", expr)
}

// Allowlist reasons. Every entry below names one of these; a new unscoped
// statement must either gain an organization_id predicate or be added here
// under a reason that is actually true for it.
const (
	reasonWorker              = "platform worker or sweep: claims, expires, recovers or reports due rows across every organization by design (lease/SKIP LOCKED/backlog); each row carries organization_id and is then processed under that row's own tenant"
	reasonIdentity            = "identity-level authentication or membership-discovery record (session, OTP challenge, security event, identity memberships) keyed by identity, session or session family; the organization is a property of the row, not the caller's filter"
	reasonProvider            = "provider-facing path: the caller is the HMAC-authenticated provider service acting for one provider, so the executing provider id / membership id is the scope; the organization is read from the row"
	reasonSource              = "inbound projection keyed by (source_service, platform id) from an execution or source authority whose event carries no tenant; the matched row supplies organization_id"
	reasonInboundEvent        = "inbound media event names an object, not a tenant; ingestion checks the event's organization against the row found (see the method comment)"
	reasonHashedLookup        = "lookup by a globally unique hashed token or API client id presented by an unauthenticated/external caller; the matched row supplies the organization"
	reasonPlatformGauge       = "platform-wide metric or backlog gauge (counts only, no tenant rows leave the process)"
	reasonPlatformDefaultRow  = "reads platform default rows (organization_id IS NULL)"
	reasonPlatformAdmin       = "platform admin read for admin-backoffice-service (adminowner source / investigation by subject), authorised by service HMAC, never reachable from a tenant route"
	reasonSelectPrefix        = "package-level SELECT column prefix; every use appends WHERE organization_id=$1 (checked in the same file)"
	reasonCommandKey          = "marketplace command operations are keyed by (operation_type, idempotency_key) where the service-built key embeds the organization-owned aggregate id; used only inside the command flow that already loaded the tenant aggregate"
	reasonOneOrgPerProvider   = "enforces one live settlement organization per provider per service: it must look across organizations by definition"
	reasonGlobalReservation   = "a provider or asset must not be double-reserved across organizations, so held reservations are counted platform-wide by resource id"
	reasonChildOfScopedParent = "child row addressed through its parent's globally unique id (approval request/step, decision, document, assignment, offer, SLA, subscription, inventory location, investigation case); callers load the parent with organization_id first"
	reasonPrimaryKeyStep      = "state-transition step addressing a row by its globally unique primary key (ids.New), called only after the same flow resolved or locked the row with an organization_id (or provider/worker) scope; static heuristic, reviewed per entry in Section 66 X5"
	reasonCorrelatedFragment  = "correlated subquery fragment joined on the outer row's organization_id; the composed statement filters organization_id=$1"
	reasonManifestSnapshot    = "manifest package snapshot addressed by manifest id inside a transfer command that already loaded the transfer and manifest with organization_id; adding the predicate is a follow-up (the warehouse files were being edited concurrently)"
)

// tenantScopingAllowlist: "file:function:table" -> why the statement is
// deliberately not filtered by organization_id.
var tenantScopingAllowlist = map[string]string{
	// added with the parameter-bound predicate rule (joins on organization_id no longer count)
	"internal/features/dispatch/repositories/repository.go:Repository.RescuesAwaitingSync:fleet_partner_rescue_cases":                                                               reasonWorker,
	"internal/features/dispatch/repositories/repository.go:Repository.RouteStopAssignmentConditions:fleet_partner_route_plans":                                                      reasonWorker,
	"internal/features/dispatch/repositories/repository.go:Repository.RouteStopAssignmentConditions:fleet_partner_route_stops":                                                      reasonWorker,
	"internal/features/fleetpartner/repositories/settlement_delivery_repository.go:Repository.UndeliveredSettlementInstructions:fleet_partner_jobs":                                 reasonWorker,
	"internal/features/fleetpartner/repositories/settlement_delivery_repository.go:Repository.UndeliveredSettlementInstructions:fleet_partner_managed_work_settlement_instructions": reasonWorker,
	"internal/features/inspections/repositories/repository.go:Repository.PendingSafetyDeclines:fleet_partner_assignment_responses":                                                  reasonWorker,
	"internal/features/inspections/repositories/repository.go:Repository.PendingSafetyDeclines:fleet_partner_provider_assignments":                                                  reasonWorker,
	"internal/features/marketplace/repositories/opportunities.go:TripRepository.ListAssignmentsBehindTrips:fleet_partner_provider_assignments":                                      reasonWorker,
	"internal/features/marketplace/repositories/opportunities.go:TripRepository.ListAssignmentsBehindTrips:fleet_partner_trip_projections":                                          reasonWorker,
	"internal/features/providers/repositories/membership_lifecycle.go:Repository.DueExpiredInvitations:fleet_partner_organization_provider_memberships":                             reasonWorker,
	"internal/features/providers/repositories/membership_lifecycle.go:Repository.DueExpiredInvitations:fleet_partner_provider_invitations":                                          reasonWorker,
	"internal/features/routes/repositories/repository.go:Repository.DueProgressRoutes:fleet_partner_route_plans":                                                                    reasonWorker,
	"internal/features/routes/repositories/repository.go:Repository.DueProgressRoutes:fleet_partner_route_stops":                                                                    reasonWorker,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.GetRecipientForProvider:fleet_partner_marketplace_request_projections":                                    reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.GetRecipientForProvider:fleet_partner_organization_provider_memberships":                                  reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.GetRecipientForProvider:fleet_partner_organization_request_offers":                                        reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.GetRecipientForProvider:fleet_partner_provider_offer_recipients":                                          reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.LockRecipientForProvider:fleet_partner_marketplace_request_projections":                                   reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.LockRecipientForProvider:fleet_partner_organization_provider_memberships":                                 reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.LockRecipientForProvider:fleet_partner_organization_request_offers":                                       reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.LockRecipientForProvider:fleet_partner_provider_offer_recipients":                                         reasonProvider,
	"internal/features/marketplace/usecases/decision_receipt.go:Service.ProviderDecisionReceipt:fleet_partner_assignment_response_evidence":                                         reasonProvider,
	"internal/features/marketplace/usecases/decision_receipt.go:Service.ProviderDecisionReceipt:fleet_partner_assignment_responses":                                                 reasonProvider,
	"internal/features/marketplace/usecases/decision_receipt.go:Service.ProviderDecisionReceipt:fleet_partner_provider_assignments":                                                 reasonProvider,
	"internal/features/marketplace/usecases/offer_receipt.go:Service.ProviderOfferDecisionReceipt:fleet_partner_organization_request_offers":                                        reasonProvider,
	"internal/features/organizations/usecases/onboarding_service.go:Service.CreateDraft:fleet_partner_organization_users":                                                           reasonIdentity,
	"internal/features/financeops/repositories/analysis.go:dimensionSQL:fleet_partner_cost_allocations":                                                                             reasonCorrelatedFragment,

	// reasonWorker
	"internal/features/analytics/repositories/repository.go:Repository.AdvanceSchedule:fleet_partner_report_definitions":                                                                    reasonWorker,
	"internal/features/analytics/repositories/repository.go:Repository.DueDefinitions:fleet_partner_report_definitions":                                                                     reasonWorker,
	"internal/features/analytics/repositories/repository.go:Repository.OrganizationsWithAnalytics:fleet_partner_automation_rules":                                                           reasonWorker,
	"internal/features/analytics/repositories/repository.go:Repository.OrganizationsWithAnalytics:fleet_partner_recommendations":                                                            reasonWorker,
	"internal/features/analytics/repositories/repository.go:Repository.OrganizationsWithAnalytics:fleet_partner_report_runs":                                                                reasonWorker,
	"internal/features/approvals/repositories/approvals.go:Repository.ExpireOverdueRequests:fleet_partner_approval_requests":                                                                reasonWorker,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.ExpireDue:fleet_partner_auth_otp_challenges":                                                                     reasonWorker,
	"internal/features/auth/repositories/sessions.go:SessionRepository.ExpireDue:fleet_partner_corporate_sessions":                                                                          reasonWorker,
	"internal/features/companywallet/repositories/repository.go:Repository.ClaimAllocations:fleet_partner_provider_allocation_instructions":                                                 reasonWorker,
	"internal/features/companywallet/repositories/withdrawals.go:Repository.ClaimWithdrawals:fleet_partner_provider_withdrawal_requests":                                                    reasonWorker,
	"internal/features/companywallet/usecases/workers.go:Service.RefreshProjections:fleet_partner_organization_wallet_provisioning":                                                         reasonWorker,
	"internal/features/companywallet/usecases/workers.go:Service.refreshSubWalletProjections:fleet_partner_provider_subwallet_links":                                                        reasonWorker,
	"internal/features/companywallet/usecases/workers.go:Service.refreshSubWalletProjections:fleet_partner_provider_subwallet_projections":                                                  reasonWorker,
	"internal/features/crm/repositories/contracts.go:Repository.ClaimAwaitingApprovalContracts:fleet_partner_contracts":                                                                     reasonWorker,
	"internal/features/crm/repositories/contracts.go:Repository.ClaimExpiringContracts:fleet_partner_contracts":                                                                             reasonWorker,
	"internal/features/crm/repositories/contracts.go:Repository.ClaimRenewalDueContracts:fleet_partner_contracts":                                                                           reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.ClaimNotifications:fleet_partner_crm_notification_operations":                                                           reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.HeartbeatNotification:fleet_partner_crm_notification_operations":                                                        reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.MarkNotificationDelivered:fleet_partner_crm_notification_operations":                                                    reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.MarkNotificationPermanent:fleet_partner_crm_notification_operations":                                                    reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.MarkNotificationRetryable:fleet_partner_crm_notification_operations":                                                    reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.MarkNotificationUnknown:fleet_partner_crm_notification_operations":                                                      reasonWorker,
	"internal/features/crm/repositories/notifications.go:Repository.RecoverExpiredNotificationLeases:fleet_partner_crm_notification_operations":                                             reasonWorker,
	"internal/features/crm/repositories/quotations.go:Repository.ClaimExpiredQuotations:fleet_partner_quotations":                                                                           reasonWorker,
	"internal/features/crm/repositories/slas.go:Repository.ClaimMissedObservations:fleet_partner_sla_observations":                                                                          reasonWorker,
	"internal/features/crm/repositories/slas.go:Repository.ClaimUnevaluatedObservations:fleet_partner_sla_observations":                                                                     reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.ClaimDeletionRequests:fleet_partner_document_deletion_requests":                                                       reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.ClaimExpiredDocuments:fleet_partner_documents":                                                                        reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.ClaimReconciliationCases:fleet_partner_document_reconciliation_cases":                                                 reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.ClaimStaleProjections:fleet_partner_documents":                                                                        reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.FailReconciliationCase:fleet_partner_document_reconciliation_cases":                                                   reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.RecoverExpiredCaseLeases:fleet_partner_document_reconciliation_cases":                                                 reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.RecoverExpiredDeletionLeases:fleet_partner_document_deletion_requests":                                                reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.ResolveReconciliationCase:fleet_partner_document_reconciliation_cases":                                                reasonWorker,
	"internal/features/documents/repositories/documents.go:Repository.SetDeletionStatus:fleet_partner_document_deletion_requests":                                                           reasonWorker,
	"internal/features/financeops/repositories/repository.go:Repository.SweepOverdue:fleet_partner_receivable_entries":                                                                      reasonWorker,
	"internal/features/governance/repositories/privacy_execution.go:Repository.ClaimPrivacyExecutions:fleet_partner_privacy_requests":                                                       reasonWorker,
	"internal/features/governance/repositories/privacy_execution.go:Repository.DepartedMemberships:fleet_partner_organization_provider_memberships":                                         reasonWorker,
	"internal/features/integrations/repositories/repository.go:Repository.PendingPublicEvents:fleet_partner_outbox":                                                                         reasonWorker,
	"internal/features/integrations/repositories/repository.go:Repository.PendingPublicEvents:fleet_partner_webhook_fanout_events":                                                          reasonWorker,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.ClaimExpired:fleet_partner_provider_assignments":                                                        reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.ClaimEnabled:fleet_partner_execution_start_operations":                                          reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.Confirm:fleet_partner_execution_start_operations":                                               reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.Fail:fleet_partner_execution_start_operations":                                                  reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.GetByAssignment:fleet_partner_execution_start_operations":                                       reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.MarkUnknown:fleet_partner_execution_start_operations":                                           reasonWorker,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.RecoverExpiredLeases:fleet_partner_execution_start_operations":                                  reasonWorker,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.ExpireDue:fleet_partner_organization_request_offers":                                                              reasonWorker,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.ExpireDue:fleet_partner_provider_offer_recipients":                                                                reasonWorker,
	"internal/features/marketplace/repositories/opportunities.go:OfferRepository.ClaimDueOffers:fleet_partner_organization_request_offers":                                                  reasonWorker,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.MarkStale:fleet_partner_marketplace_request_projections":                                                reasonWorker,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.ListForReconciliation:fleet_partner_trip_projections":                                              reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:AssignmentRepository.ClaimDueFollowups:fleet_partner_decline_followup_actions":                                            reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:AssignmentRepository.CountStaleOpenReassignmentCases:fleet_partner_reassignment_cases":                                    reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:AssignmentRepository.ListStaleOpenReassignmentCases:fleet_partner_reassignment_cases":                                     reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:CommandRepository.ClaimDue:fleet_partner_marketplace_command_operations":                                                  reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ClaimReconciliationCases:fleet_partner_projection_reconciliation_cases":                                    reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ClaimTripReconciliationLease:fleet_partner_projection_reconciliation_cases":                                reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ListDeadLetteredCases:fleet_partner_projection_reconciliation_cases":                                       reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.MarkStaleTrips:fleet_partner_trip_projections":                                                             reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.RecoverExpiredReconciliationLeases:fleet_partner_projection_reconciliation_cases":                          reasonWorker,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ReplayReconciliationCase:fleet_partner_projection_reconciliation_cases":                                    reasonWorker,
	"internal/features/organizations/repositories/verification_wallet_closure.go:OnboardingRepository.ListApprovedVerificationsToRefresh:fleet_partner_organization_verification_requests":  reasonWorker,
	"internal/features/organizations/repositories/verification_wallet_closure.go:OnboardingRepository.ListVerificationRequestsToReconcile:fleet_partner_organization_verification_requests": reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.ClaimReconciliations:fleet_partner_private_execution_reconciliation_cases":                                   reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.DeadLetterReconciliation:fleet_partner_private_execution_reconciliation_cases":                               reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.HeartbeatReconciliation:fleet_partner_private_execution_reconciliation_cases":                                reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.RecoverExpiredReconciliations:fleet_partner_private_execution_reconciliation_cases":                          reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.ResolveReconciliation:fleet_partner_private_execution_reconciliation_cases":                                  reasonWorker,
	"internal/features/privateoperations/repositories/repository.go:Repository.RetryReconciliation:fleet_partner_private_execution_reconciliation_cases":                                    reasonWorker,
	"internal/features/providers/repositories/membership_lifecycle.go:Repository.DueUnavailabilityEnds:fleet_partner_organization_provider_memberships":                                     reasonWorker,
	"internal/features/providers/repositories/membership_lifecycle.go:Repository.EndingMemberships:fleet_partner_organization_provider_memberships":                                         reasonWorker,
	"internal/features/providers/repositories/sagas.go:Repository.ClaimDueSagas:fleet_partner_provider_provisioning_sagas":                                                                  reasonWorker,
	"internal/features/providers/repositories/sagas.go:Repository.ClaimInvitationResend:fleet_partner_provider_invitations":                                                                 reasonWorker,
	"internal/features/providers/repositories/sagas.go:Repository.ExpireDueInvitations:fleet_partner_provider_invitations":                                                                  reasonWorker,
	"internal/features/providers/repositories/sagas.go:Repository.ExpireInvitation:fleet_partner_provider_invitations":                                                                      reasonWorker,
	"internal/features/retention/service.go:Service.ScanAndReport:fleet_partner_job_attempts":                                                                                               reasonWorker,
	"internal/features/retention/service.go:Service.ScanAndReport:fleet_partner_jobs":                                                                                                       reasonWorker,
	"internal/features/retention/service.go:Service.ScanAndReport:fleet_partner_scheduled_task_runs":                                                                                        reasonWorker,
	"internal/features/specialized/repositories/repository.go:Repository.EnabledOrganizations:fleet_partner_organization_capabilities":                                                      reasonWorker,
	"internal/features/staff/repositories/invitations.go:InvitationRepository.ExpireDue:fleet_partner_organization_staff_invitations":                                                       reasonWorker,
	"internal/features/tracking/repositories/repository.go:Repository.StaleProjections:fleet_partner_tracking_projections":                                                                  reasonWorker,
	"internal/features/tracking/repositories/repository.go:Repository.SweepProjections:fleet_partner_tracking_projections":                                                                  reasonWorker,

	// reasonIdentity
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.Consume:fleet_partner_auth_otp_challenges":               reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.Create:fleet_partner_auth_otp_challenges":                reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.GetByID:fleet_partner_auth_otp_challenges":               reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.Latest:fleet_partner_auth_otp_challenges":                reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.LockForVerification:fleet_partner_auth_otp_challenges":   reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.RecordDelivery:fleet_partner_auth_otp_challenges":        reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.RecordFailedAttempt:fleet_partner_auth_otp_challenges":   reasonIdentity,
	"internal/features/auth/repositories/challenges.go:ChallengeRepository.Rotate:fleet_partner_auth_otp_challenges":                reasonIdentity,
	"internal/features/auth/repositories/security_events.go:SecurityEventRepository.CountByType:fleet_partner_auth_security_events": reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.FamilyCompromised:fleet_partner_corporate_sessions":          reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.GetByID:fleet_partner_corporate_sessions":                    reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.ListForIdentity:fleet_partner_corporate_sessions":            reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.LockByID:fleet_partner_corporate_sessions":                   reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.LockByRefreshHash:fleet_partner_corporate_sessions":          reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.OrganizationForSession:fleet_partner_corporate_sessions":     reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.Revoke:fleet_partner_corporate_sessions":                     reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.RevokeActiveFamily:fleet_partner_corporate_sessions":         reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.RevokeFamily:fleet_partner_corporate_sessions":               reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.RevokeForIdentity:fleet_partner_corporate_sessions":          reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.RevokeForOrganizationUser:fleet_partner_corporate_sessions":  reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.RotateRefresh:fleet_partner_corporate_sessions":              reasonIdentity,
	"internal/features/auth/repositories/sessions.go:SessionRepository.Status:fleet_partner_corporate_sessions":                     reasonIdentity,
	"internal/features/auth/usecases/phone_change.go:Service.ChangePhone:fleet_partner_auth_otp_challenges":                         reasonIdentity,
	"internal/features/auth/usecases/profile.go:Service.CurrentProfile:fleet_partner_organization_users":                            reasonIdentity,
	"internal/features/staff/repositories/members.go:MemberRepository.ListForIdentity:fleet_partner_organization_users":             reasonIdentity,

	// reasonProvider
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.FindAcknowledgementByIdempotencyKey:fleet_partner_assignment_acknowledgements":    reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.FindResponseByClientID:fleet_partner_assignment_responses":                        reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.GetAcknowledgement:fleet_partner_assignment_acknowledgements":                     reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.GetByIDUnscoped:fleet_partner_provider_assignments":                               reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.GetForProvider:fleet_partner_provider_assignments":                                reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.ListForProvider:fleet_partner_provider_assignments":                               reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.LockByID:fleet_partner_provider_assignments":                                      reasonProvider,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.LockForProvider:fleet_partner_provider_assignments":                               reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.ListRecipientsForProvider:fleet_partner_organization_provider_memberships":                  reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.ListRecipientsForProvider:fleet_partner_provider_offer_recipients":                          reasonProvider,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.LockRecipientForMembership:fleet_partner_provider_offer_recipients":                         reasonProvider,
	"internal/features/marketplace/repositories/opportunities.go:ProjectionRepository.ListBySourceRequest:fleet_partner_marketplace_request_projections":              reasonProvider,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.FindBySourceRequestAnyOrganization:fleet_partner_marketplace_request_projections": reasonProvider,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.GetBySourceTripAnyOrganization:fleet_partner_trip_projections":               reasonProvider,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.advanceFromSource:fleet_partner_trip_projections":                            reasonProvider,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.lockBySourceTrip:fleet_partner_trip_projections":                             reasonProvider,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.GetBySourceTrip:fleet_partner_trip_projections":                                      reasonProvider,
	"internal/features/providers/repositories/providers.go:Repository.ListMembershipsByProvider:fleet_partner_organization_provider_memberships":                      reasonProvider,
	"internal/features/providers/repositories/sagas.go:Repository.ScheduleSagaRetry:fleet_partner_provider_provisioning_sagas":                                        reasonProvider,
	"internal/features/providers/repositories/sagas.go:Repository.SetSagaAssociation:fleet_partner_provider_provisioning_sagas":                                       reasonProvider,
	"internal/features/providers/repositories/sagas.go:Repository.SetSubWalletStatus:fleet_partner_provider_subwallet_links":                                          reasonProvider,
	"internal/features/providers/repositories/sagas.go:Repository.UpdateSagaStep:fleet_partner_provider_provisioning_sagas":                                           reasonProvider,

	// reasonSource
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.HasOpenGap:fleet_partner_projection_gaps":  reasonSource,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ResolveGaps:fleet_partner_projection_gaps": reasonSource,
	"internal/features/tracking/repositories/repository.go:Repository.LockProjection:fleet_partner_tracking_projections":    reasonSource,

	// reasonInboundEvent
	"internal/features/documents/repositories/documents.go:Repository.GetByMediaObject:fleet_partner_documents": reasonInboundEvent,

	// reasonHashedLookup
	"internal/features/crm/repositories/quotations.go:Repository.FindAccessTokenByHash:fleet_partner_quotation_access_tokens":               reasonHashedLookup,
	"internal/features/integrations/repositories/repository.go:Repository.ClientCredential:fleet_partner_organization_api_clients":          reasonHashedLookup,
	"internal/features/staff/repositories/invitations.go:InvitationRepository.LockByTokenHash:fleet_partner_organization_staff_invitations": reasonHashedLookup,

	// reasonPlatformGauge
	"internal/features/crm/repositories/contacts.go:Repository.CountContacts:fleet_partner_customer_contacts":                                       reasonPlatformGauge,
	"internal/features/crm/repositories/contracts.go:Repository.CountContractsByStatus:fleet_partner_contracts":                                     reasonPlatformGauge,
	"internal/features/crm/repositories/credit.go:Repository.CountCreditHolds:fleet_partner_customer_credit_profiles":                               reasonPlatformGauge,
	"internal/features/crm/repositories/customers.go:Repository.CountCustomersByStatus:fleet_partner_company_customers":                             reasonPlatformGauge,
	"internal/features/crm/repositories/locations.go:Repository.CountLocations:fleet_partner_customer_locations":                                    reasonPlatformGauge,
	"internal/features/crm/repositories/notifications.go:Repository.NotificationBacklog:fleet_partner_crm_notification_operations":                  reasonPlatformGauge,
	"internal/features/crm/repositories/opportunities.go:Repository.CountOpportunitiesByStage:fleet_partner_sales_opportunities":                    reasonPlatformGauge,
	"internal/features/crm/repositories/slas.go:Repository.CountObservationsByOutcome:fleet_partner_sla_observations":                               reasonPlatformGauge,
	"internal/features/crm/repositories/slas.go:Repository.CountSLAs:fleet_partner_service_level_agreements":                                        reasonPlatformGauge,
	"internal/features/integrations/repositories/repository.go:Repository.WebhookAggregates:fleet_partner_webhook_deliveries":                       reasonPlatformGauge,
	"internal/features/integrations/repositories/repository.go:Repository.WebhookAggregates:fleet_partner_webhook_subscriptions":                    reasonPlatformGauge,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.CountByStatus:fleet_partner_execution_start_operations": reasonPlatformGauge,

	// reasonPlatformDefaultRow
	"internal/features/eligibility/repositories/decisions.go:Repository.ActivePolicy:fleet_partner_eligibility_policies": reasonPlatformDefaultRow,

	// reasonPlatformAdmin
	"internal/features/admininvestigations/executor.go:Executor.Current:fleet_partner_admin_investigations": reasonPlatformAdmin,
	"internal/features/adminresources/source.go:Source:fleet_partner_role_bindings":                         reasonPlatformAdmin,

	// reasonSelectPrefix
	"internal/features/integrations/repositories/repository.go:<package>:fleet_partner_organization_api_clients": reasonSelectPrefix,
	"internal/features/integrations/repositories/repository.go:<package>:fleet_partner_webhook_deliveries":       reasonSelectPrefix,
	"internal/features/integrations/repositories/repository.go:<package>:fleet_partner_webhook_subscriptions":    reasonSelectPrefix,

	// reasonCommandKey
	"internal/features/marketplace/repositories/trips_commands.go:CommandRepository.GetByIdempotencyKey:fleet_partner_marketplace_command_operations": reasonCommandKey,

	// reasonOneOrgPerProvider
	"internal/features/providers/repositories/providers.go:Repository.FindLiveByProvider:fleet_partner_organization_provider_memberships": reasonOneOrgPerProvider,

	// reasonGlobalReservation
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.CountHeld:fleet_partner_assignment_reservations":          reasonGlobalReservation,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.CountHeldExcluding:fleet_partner_assignment_reservations": reasonGlobalReservation,

	// reasonChildOfScopedParent
	"internal/features/admininvestigations/executor.go:Executor.Apply:fleet_partner_admin_investigations":                                        reasonChildOfScopedParent,
	"internal/features/admininvestigations/executor.go:Executor.applyPlatformCommand:fleet_partner_admin_investigations":                         reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.CountApprovals:fleet_partner_approval_decisions":                           reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.CountStepApprovals:fleet_partner_approval_decisions":                       reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.FindDecisionByApprover:fleet_partner_approval_decisions":                   reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.FindDecisionByClientID:fleet_partner_approval_decisions":                   reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.FindDecisionOnBehalfOf:fleet_partner_approval_decisions":                   reasonChildOfScopedParent,
	"internal/features/approvals/repositories/approvals.go:Repository.ListDecisions:fleet_partner_approval_decisions":                            reasonChildOfScopedParent,
	"internal/features/assets/repositories/inventory_balances.go:Repository.ApplyLocationBalance:fleet_partner_inventory_balances":               reasonChildOfScopedParent,
	"internal/features/crm/repositories/slas.go:Repository.FindObservation:fleet_partner_sla_observations":                                       reasonChildOfScopedParent,
	"internal/features/crm/repositories/slas.go:Repository.LatestObservationVersion:fleet_partner_sla_observations":                              reasonChildOfScopedParent,
	"internal/features/documents/repositories/documents.go:Repository.OpenCaseFor:fleet_partner_document_reconciliation_cases":                   reasonChildOfScopedParent,
	"internal/features/eligibility/repositories/decisions.go:Repository.hydrate:fleet_partner_eligibility_decision_sources":                      reasonChildOfScopedParent,
	"internal/features/integrations/repositories/repository.go:Repository.NextAttempt:fleet_partner_webhook_deliveries":                          reasonChildOfScopedParent,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.GetResponse:fleet_partner_assignment_responses":              reasonChildOfScopedParent,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.ReleaseReservations:fleet_partner_assignment_reservations":   reasonChildOfScopedParent,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.FindRecipientByClientResponse:fleet_partner_provider_offer_recipients": reasonChildOfScopedParent,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.MarkLosersOfRace:fleet_partner_provider_offer_recipients":              reasonChildOfScopedParent,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.ReopenLostRaceRecipients:fleet_partner_provider_offer_recipients":      reasonChildOfScopedParent,

	// reasonPrimaryKeyStep
	"internal/features/adminresources/source.go:Source:fleet_partner_contracts":                                                                                   reasonPrimaryKeyStep,
	"internal/features/adminresources/source.go:Source:fleet_partner_quotations":                                                                                  reasonPrimaryKeyStep,
	"internal/features/approvals/repositories/approvals.go:Repository.CompleteStep:fleet_partner_approval_steps":                                                  reasonPrimaryKeyStep,
	"internal/features/compliance/repositories/repository.go:Repository.SetStatusRestriction:fleet_partner_compliance_statuses":                                   reasonPrimaryKeyStep,
	"internal/features/crm/repositories/quotations.go:Repository.RecordTokenView:fleet_partner_quotation_access_tokens":                                           reasonPrimaryKeyStep,
	"internal/features/integrations/repositories/repository.go:Repository.SetDeliveryJob:fleet_partner_webhook_deliveries":                                        reasonPrimaryKeyStep,
	"internal/features/integrations/repositories/repository.go:Repository.TouchAPIClient:fleet_partner_organization_api_clients":                                  reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.CreateAcknowledgement:fleet_partner_provider_assignments":                     reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.SetExecutionStatus:fleet_partner_provider_assignments":                        reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/assignments.go:AssignmentRepository.Transition:fleet_partner_provider_assignments":                                reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.Replay:fleet_partner_execution_start_operations":                      reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/execution_start.go:ExecutionStartRepository.SetStatus:fleet_partner_execution_start_operations":                   reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.GetByIDUnscoped:fleet_partner_organization_request_offers":                              reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.RecordRecipientDelivery:fleet_partner_provider_offer_recipients":                        reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.SetRecipientStatus:fleet_partner_provider_offer_recipients":                             reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/offers.go:OfferRepository.SetSourceReservation:fleet_partner_organization_request_offers":                         reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/opportunities.go:ProjectionRepository.SetExpiresAt:fleet_partner_marketplace_request_projections":                 reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.ApplySourceEvent:fleet_partner_marketplace_request_projections":               reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.ReconcileFromSource:fleet_partner_marketplace_request_projections":            reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.SetFreshness:fleet_partner_marketplace_request_projections":                   reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.SetPlatformTripID:fleet_partner_marketplace_request_projections":              reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.SetProjectionStatusUnversioned:fleet_partner_marketplace_request_projections": reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/projections.go:ProjectionRepository.SetSourceStatus:fleet_partner_marketplace_request_projections":                reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trip_delivery_outcomes.go:TripRepository.ApplyDeliveryFailure:fleet_partner_trip_projections":                     reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trip_delivery_outcomes.go:TripRepository.ApplyRecipientConfirmation:fleet_partner_trip_projections":               reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.ReconcileTripFromSource:fleet_partner_trip_projections":                  reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trip_projection_events.go:TripRepository.markFreshness:fleet_partner_trip_projections":                            reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trips_commands.go:AssignmentRepository.ResolveReassignmentCase:fleet_partner_reassignment_cases":                  reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trips_commands.go:AssignmentRepository.SetFollowupStatus:fleet_partner_decline_followup_actions":                  reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trips_commands.go:CommandRepository.SetStatus:fleet_partner_marketplace_command_operations":                       reasonPrimaryKeyStep,
	"internal/features/marketplace/repositories/trips_commands.go:TripRepository.ResolveReconciliation:fleet_partner_projection_reconciliation_cases":             reasonPrimaryKeyStep,
	"internal/features/providers/repositories/sagas.go:Repository.CancelInvitation:fleet_partner_provider_invitations":                                            reasonPrimaryKeyStep,
	"internal/features/providers/repositories/sagas.go:Repository.ConfirmInvitationResend:fleet_partner_provider_invitations":                                     reasonPrimaryKeyStep,
	"internal/features/providers/repositories/sagas.go:Repository.RecordInvitationDelivery:fleet_partner_provider_invitations":                                    reasonPrimaryKeyStep,
	"internal/features/providers/repositories/sagas.go:Repository.ReleaseInvitationResend:fleet_partner_provider_invitations":                                     reasonPrimaryKeyStep,
	"internal/features/providers/repositories/sagas.go:Repository.SetInvitationOutcome:fleet_partner_provider_invitations":                                        reasonPrimaryKeyStep,
	"internal/features/staff/repositories/invitations.go:InvitationRepository.MarkAccepted:fleet_partner_organization_staff_invitations":                          reasonPrimaryKeyStep,
	"internal/features/staff/repositories/invitations.go:InvitationRepository.RecordDelivery:fleet_partner_organization_staff_invitations":                        reasonPrimaryKeyStep,
	"internal/features/staff/repositories/roles.go:RoleRepository.classifyRoleFailure:fleet_partner_roles":                                                        reasonPrimaryKeyStep,

	// reasonManifestSnapshot
	"internal/features/warehouse/repositories/operations.go:Repository.ManifestPackageSnapshot:fleet_partner_manifest_items": reasonManifestSnapshot,
	"internal/features/warehouse/repositories/operations.go:Repository.ManifestPackageSnapshot:fleet_partner_packages":       reasonManifestSnapshot,
}

// repositorySignatureAllowlist: "file:Receiver.Method" -> why the method
// scopes by organization_id without receiving it from the caller.
var repositorySignatureAllowlist = map[string]string{
	"internal/features/privateoperations/repositories/repository.go:Repository.DeadLetterExecution":     reasonWorker,
	"internal/features/providers/repositories/membership_lifecycle.go:Repository.DueExpiredInvitations": reasonWorker,
}
