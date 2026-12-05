package walletrepositories

import "testing"

func TestRestrictionBlocksOnlyWhatItNames(t *testing.T) {
	for _, tc := range []struct {
		restriction     string
		spend, withdraw bool
	}{
		{RestrictionSpendBlocked, true, false},
		{RestrictionWithdrawalsBlocked, false, true},
		{RestrictionAllBlocked, true, true},
		{"", false, false},
		{"UNKNOWN", false, false},
	} {
		if RestrictionBlocks(tc.restriction, false) != tc.spend || RestrictionBlocks(tc.restriction, true) != tc.withdraw {
			t.Errorf("%q: spend=%v withdraw=%v", tc.restriction, RestrictionBlocks(tc.restriction, false), RestrictionBlocks(tc.restriction, true))
		}
	}
}
