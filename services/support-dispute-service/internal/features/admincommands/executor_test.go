package admincommands

import (
	"testing"

	"cosmicforge/logistics/shared/go/admincommand"
)

// Every action is either a case action or a help-centre action, and none is
// gated on a native Support grant: Centralized Admin authorizes them all.
func TestEveryActionIsDispatchedWithoutANativeGrant(t *testing.T) {
	spec := Spec()
	if spec.Owner != "support-dispute-service" || len(spec.Actions) != 17 || len(caseActions)+len(helpActions) != len(spec.Actions) {
		t.Fatalf("dictionary drift: %d actions, %d case actions, %d help actions", len(spec.Actions), len(caseActions), len(helpActions))
	}
	for action := range spec.Actions {
		if IsHelpAction(action) == IsCaseAction(action) {
			t.Fatalf("%s: help=%v case=%v", action, IsHelpAction(action), IsCaseAction(action))
		}
		if IsHelpAction(action) && (spec.Actions[action].RequiresApproval || spec.Actions[action].VersionOf != admincommand.VersionCase || !spec.Actions[action].RequiresCase) {
			t.Fatalf("%s is not a case-fenced content action", action)
		}
	}
	// No second approval is required (owner decision 2026-12-05).
	for _, action := range []string{"RESOLVE_DISPUTE", "RECORD_DISPUTE_REMEDY"} {
		if spec.Actions[action].RequiresApproval {
			t.Fatalf("%s requires a second approval", action)
		}
	}
}

func TestTransitionAdjacencyHasNoTerminalExit(t *testing.T) {
	for _, terminalState := range []string{"resolved", "closed"} {
		if len(transitions[terminalState]) != 0 {
			t.Fatalf("%s has an exit", terminalState)
		}
	}
	if transitions["open"]["awaiting_evidence"] || !transitions["open"]["under_review"] || !transitions["under_review"]["awaiting_evidence"] {
		t.Fatal("adjacency drifted")
	}
}

func TestCommandRuntimeDefaultsOff(t *testing.T) {
	h, err := admincommand.Runtime(nil, Spec(), Executor{}, "SUPPORT_DISPUTE")
	if err != nil || h.Service.WriteEnabled || h.Service.ReadEnabled {
		t.Fatalf("command runtime must default off: %v", err)
	}
}
