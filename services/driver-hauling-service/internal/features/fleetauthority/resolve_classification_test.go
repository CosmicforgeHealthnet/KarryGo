package fleetauthority

import "testing"

func TestResolveClassificationVocabulary(t *testing.T) {
	cases := []struct {
		email, phone, same bool
		want               string
	}{
		{false, false, false, MatchNone},
		{true, true, true, MatchSingle},
		{true, true, false, MatchSplit},
		{true, false, false, MatchAmbiguous},
		{false, true, false, MatchAmbiguous},
	}
	for _, tc := range cases {
		if got := ResolveClassification(tc.email, tc.phone, tc.same); got != tc.want {
			t.Errorf("ResolveClassification(%v,%v,%v)=%s want %s", tc.email, tc.phone, tc.same, got, tc.want)
		}
	}
}
