package observability

import (
	"encoding/json"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/goccy/go-yaml"

	platform "cosmicforge/logistics/shared/go/observability"
)

// Section 65.3 / 71.5.2 gate for deploy/monitoring/fleet: the alert rules and
// dashboard parse, every metric they reference is emitted somewhere in this
// service's (non-test) source, every histogram they read has real buckets,
// every grouping label is bounded, and every alert names a runbook that
// exists. promtool (CI) additionally checks PromQL syntax.

type ruleFile struct {
	Groups []struct {
		Name  string `yaml:"name"`
		Rules []struct {
			Alert       string            `yaml:"alert"`
			Expr        string            `yaml:"expr"`
			For         string            `yaml:"for"`
			Labels      map[string]string `yaml:"labels"`
			Annotations map[string]string `yaml:"annotations"`
		} `yaml:"rules"`
	} `yaml:"groups"`
}

func repoRoot(t *testing.T) string {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "..")
}

var (
	metricRef     = regexp.MustCompile(`\bfleet_partner_[a-z0-9_]+\b`)
	stringLiteral = regexp.MustCompile(`"(fleet_partner_[a-z0-9_]+)"`)
	groupingLabel = regexp.MustCompile(`\b(?:by|without)\s*\(([^)]*)\)`)
)

// emittedNames collects every fleet_partner_* string literal in the service's
// non-test Go source: a metric is only emitted if some code names it.
func emittedNames(t *testing.T) map[string]bool {
	t.Helper()
	serviceRoot := filepath.Join(repoRoot(t), "services", "fleet-partner-service")
	names := map[string]bool{}
	err := filepath.WalkDir(serviceRoot, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return nil
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		for _, m := range stringLiteral.FindAllStringSubmatch(string(raw), -1) {
			names[m[1]] = true
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range DurableGaugeQueries() {
		names[q.Name] = true
	}
	return names
}

func durationBase(ref string) (string, string) {
	for _, suffix := range []string{"_seconds_bucket", "_seconds_count", "_seconds_sum"} {
		if strings.HasSuffix(ref, suffix) {
			return strings.TrimSuffix(ref, suffix), suffix
		}
	}
	return ref, ""
}

func checkExpression(t *testing.T, where string, expr string, emitted map[string]bool, bucketed func(string) bool) {
	t.Helper()
	for _, problem := range expressionProblems(where, expr, emitted, bucketed) {
		t.Error(problem)
	}
}

func expressionProblems(where string, expr string, emitted map[string]bool, bucketed func(string) bool) []string {
	var problems []string
	refs := metricRef.FindAllString(expr, -1)
	if len(refs) == 0 {
		problems = append(problems, where+": expression references no fleet_partner metric")
	}
	for _, ref := range refs {
		base, suffix := durationBase(ref)
		switch {
		case suffix != "" && emitted[base]:
			if suffix == "_seconds_bucket" && !bucketed(base) {
				problems = append(problems, where+": "+ref+" reads buckets but "+base+" has none registered in NewMetrics")
			}
		case emitted[ref]:
		default:
			problems = append(problems, where+": metric "+ref+" is not emitted by fleet-partner-service")
		}
	}
	for _, m := range groupingLabel.FindAllStringSubmatch(expr, -1) {
		for _, label := range strings.Split(m[1], ",") {
			label = strings.TrimSpace(label)
			if label == "" || label == "le" {
				continue
			}
			if !platform.LabelKeyIsLowCardinality(label) {
				problems = append(problems, where+": grouping label "+label+" is not bounded")
			}
		}
	}
	return problems
}

func bucketChecker() func(string) bool {
	m := NewMetrics()
	return func(base string) bool {
		m.ObserveDuration(base, map[string]string{"probe": "x"}, time.Millisecond)
		return strings.Contains(m.Render(), base+`_seconds_bucket{probe="x",le=`)
	}
}

func TestFleetAlertRulesParseAndReferenceEmittedMetrics(t *testing.T) {
	root := repoRoot(t)
	raw, err := os.ReadFile(filepath.Join(root, "deploy", "monitoring", "fleet", "alerts.rules.yml"))
	if err != nil {
		t.Fatal(err)
	}
	var rules ruleFile
	if err := yaml.Unmarshal(raw, &rules); err != nil {
		t.Fatalf("alerts.rules.yml does not parse: %v", err)
	}
	emitted := emittedNames(t)
	bucketed := bucketChecker()
	seen := map[string]bool{}
	count := 0
	for _, group := range rules.Groups {
		if group.Name == "" || len(group.Rules) == 0 {
			t.Errorf("group %q is empty or unnamed", group.Name)
		}
		for _, rule := range group.Rules {
			count++
			where := group.Name + "/" + rule.Alert
			if rule.Alert == "" || seen[rule.Alert] {
				t.Errorf("%s: alert name missing or duplicated", where)
			}
			seen[rule.Alert] = true
			if sev := rule.Labels["severity"]; sev != "warning" && sev != "critical" {
				t.Errorf("%s: severity %q must be warning or critical", where, sev)
			}
			if rule.Annotations["summary"] == "" {
				t.Errorf("%s: summary annotation required", where)
			}
			runbook := rule.Annotations["runbook"]
			if runbook == "" {
				t.Errorf("%s: runbook annotation required", where)
			} else if _, err := os.Stat(filepath.Join(root, filepath.FromSlash(runbook))); err != nil {
				t.Errorf("%s: runbook %s does not exist", where, runbook)
			}
			if rule.For != "" {
				if _, err := time.ParseDuration(rule.For); err != nil {
					t.Errorf("%s: for %q is not a duration", where, rule.For)
				}
			}
			checkExpression(t, where, rule.Expr, emitted, bucketed)
		}
	}
	// The Section 65.3 alert set the specification names explicitly.
	for _, required := range []string{
		"FleetHTTP5xxFastBurn", "FleetHTTPLatencyP95High", "FleetOutboxOldestPendingWarning",
		"FleetOutboxOldestPendingCritical", "FleetInboxGap", "FleetJobLeasesExpired",
		"FleetOutboxDeadLetters", "FleetJobDeadLetterGrowth", "FleetWalletDivergenceUnresolved",
		"FleetProjectionStale", "FleetSecurityDenialAnomaly",
	} {
		if !seen[required] {
			t.Errorf("required alert %s is missing", required)
		}
	}
	if count == 0 {
		t.Fatal("no rules found")
	}
}

func TestFleetDashboardReferencesEmittedMetrics(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(repoRoot(t), "deploy", "monitoring", "fleet", "dashboard.json"))
	if err != nil {
		t.Fatal(err)
	}
	var dashboard struct {
		UID    string `json:"uid"`
		Panels []struct {
			ID      int    `json:"id"`
			Type    string `json:"type"`
			Title   string `json:"title"`
			Targets []struct {
				Expr string `json:"expr"`
			} `json:"targets"`
		} `json:"panels"`
	}
	if err := json.Unmarshal(raw, &dashboard); err != nil {
		t.Fatalf("dashboard.json does not parse: %v", err)
	}
	if dashboard.UID == "" {
		t.Fatal("dashboard uid required")
	}
	emitted := emittedNames(t)
	bucketed := bucketChecker()
	ids := map[int]bool{}
	for _, panel := range dashboard.Panels {
		if ids[panel.ID] {
			t.Errorf("duplicate panel id %d", panel.ID)
		}
		ids[panel.ID] = true
		if panel.Type == "row" {
			continue
		}
		if len(panel.Targets) == 0 {
			t.Errorf("panel %q has no targets", panel.Title)
		}
		for _, target := range panel.Targets {
			checkExpression(t, "panel "+panel.Title, target.Expr, emitted, bucketed)
		}
	}
}

// TestCheckerRejectsUnknownMetric proves the gate is not vacuous.
func TestCheckerRejectsUnknownMetric(t *testing.T) {
	if len(expressionProblems("probe", `sum(fleet_partner_metric_that_does_not_exist_total)`, map[string]bool{}, func(string) bool { return true })) == 0 {
		t.Fatal("an unknown metric must fail the check")
	}
	if len(expressionProblems("probe", `sum by (organization_id) (fleet_partner_x)`, map[string]bool{"fleet_partner_x": true}, func(string) bool { return true })) == 0 {
		t.Fatal("an identifier grouping label must fail the check")
	}
}
