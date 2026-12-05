package admincommands

import "testing"

func TestWalletCommandDictionaryHasNoDirectLedgerOrCompletionSetter(t *testing.T) {
	spec := Spec()
	for _, required := range []string{"RESTRICT_ACCOUNT", "REQUEST_REFUND", "APPROVE_REFUND", "REQUEST_REVERSAL", "APPROVE_REVERSAL", "REQUEST_SETTLEMENT", "APPROVE_SETTLEMENT", "APPROVE_PROVIDER_WITHDRAWAL", "REJECT_PROVIDER_WITHDRAWAL"} {
		if _, ok := spec.Actions[required]; !ok {
			t.Errorf("missing owner-backed action %s", required)
		}
	}
	for _, forbidden := range []string{"ADJUST_BALANCE", "FORCE_PAID", "FORCE_REFUND", "FORCE_SETTLEMENT", "POST_LEDGER", "MARK_PAYOUT_COMPLETE"} {
		if _, ok := spec.Actions[forbidden]; ok {
			t.Errorf("unsafe generic financial setter registered: %s", forbidden)
		}
	}
	for action, operation := range spec.Actions {
		if operation.VersionOf == "" {
			t.Errorf("%s is not source/case version fenced", action)
		}
		// No second approval is required (owner decision 2026-12-05); Wallet's
		// approval policy and separation of duties run inside the executor.
		if operation.RequiresApproval {
			t.Errorf("%s requires a second approval", action)
		}
	}
}

func TestHolderControlActionsNeedNoSecondApprovalAndAreVersionFenced(t *testing.T) {
	spec := Spec()
	for action, kind := range map[string]string{"RESTRICT_WALLET": "wallet-holders", "UNRESTRICT_WALLET": "wallet-holders", "ADJUST_WALLET": "wallet-holders", "RESET_TRANSACTION_PIN": "transaction-pins"} {
		operation, ok := spec.Actions[action]
		if !ok || operation.RequiresApproval || operation.VersionOf != "SUBJECT" || len(operation.SubjectKinds) != 1 || operation.SubjectKinds[0] != kind {
			t.Errorf("%s: %#v", action, operation)
		}
	}
	if holderAccountType("customer") != "customer_available" || holderAccountType("provider") != "provider_payable" {
		t.Fatal("adjustment balance changed")
	}
}
