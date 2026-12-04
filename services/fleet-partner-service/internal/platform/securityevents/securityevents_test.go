package securityevents

import "testing"

func TestLevelIsExplainable(t *testing.T) {
	cases := []struct {
		reasons []string
		want    string
	}{
		{nil, RiskLow},
		{[]string{RuleNewNetwork}, RiskMedium},
		{[]string{RuleNewDevice}, RiskMedium},
		{[]string{RuleNewNetwork, RuleNewDevice}, RiskHigh},
		{[]string{RuleDenialBurst}, RiskHigh},
		{[]string{RuleRefreshReuse}, RiskHigh},
	}
	for _, c := range cases {
		if got := Level(c.reasons); got != c.want {
			t.Errorf("Level(%v) = %s, want %s", c.reasons, got, c.want)
		}
	}
}

func TestRedactDetailsBoundsAndMasks(t *testing.T) {
	long := make([]byte, 1000)
	for i := range long {
		long[i] = 'a'
	}
	out := redactDetails(map[string]any{"password": "x", "route": string(long)})
	if out["password"] != "[REDACTED]" || len(out["route"].(string)) != 256 {
		t.Fatalf("details = %v", out)
	}
}
