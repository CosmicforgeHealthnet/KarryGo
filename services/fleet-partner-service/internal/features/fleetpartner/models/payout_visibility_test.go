package models

import "testing"

// Spec 64.3: the internal payout visibility setting is separate from the
// customer fare; once chosen, fare and commission are never shown.
func TestApplyInternalPayoutVisibility(t *testing.T) {
	open := ProviderFinancialVisibilityPolicy{ShowCustomerFare: true, ShowCommissionRate: true, ShowOwnEarning: true, ShowProviderShare: true, ShowPayroll: true, ShowTips: true}
	if got := ApplyInternalPayoutVisibility(open, map[string]bool{}); got != open {
		t.Fatalf("unchosen setting changed the policy: %+v", got)
	}
	hidden := ApplyInternalPayoutVisibility(open, map[string]bool{VisibilityInternalPayoutVisible: false})
	if hidden.ShowOwnEarning || hidden.ShowProviderShare || hidden.ShowTips || hidden.ShowCustomerFare || hidden.ShowCommissionRate || !hidden.ShowPayroll {
		t.Fatalf("hidden payout = %+v", hidden)
	}
	visible := ApplyInternalPayoutVisibility(ConservativeVisibilityPolicy(), map[string]bool{VisibilityInternalPayoutVisible: true, VisibilityShowCustomerFare: true})
	if !visible.ShowOwnEarning || !visible.ShowProviderShare || visible.ShowCustomerFare || visible.ShowCommissionRate {
		t.Fatalf("visible payout = %+v", visible)
	}
	if def := ApplyInternalPayoutVisibility(ConservativeVisibilityPolicy(), nil); def.ShowOwnEarning {
		t.Fatal("payout must be hidden by default")
	}
}
