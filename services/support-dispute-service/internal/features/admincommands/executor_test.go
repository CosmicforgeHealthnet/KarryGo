package admincommands

import (
	"testing"

	"cosmicforge/logistics/shared/go/admincommand"
)

func TestEveryActionHasExactlyOneNativeGrant(t *testing.T) {
	spec := Spec()
	if spec.Owner != "support-dispute-service" || len(spec.Actions) != 17 || len(permissions)+len(helpActions) != len(spec.Actions) {
		t.Fatalf("dictionary drift: %d actions, %d grants, %d help actions", len(spec.Actions), len(permissions), len(helpActions))
	}
	for action := range spec.Actions {
		// Help-centre content is authorized by HQ alone; every case action
		// keeps its native Support grant.
		if IsHelpAction(action) != (Permission(action) == "") {
			t.Fatalf("%s: help=%v grant=%q", action, IsHelpAction(action), Permission(action))
		}
		if IsHelpAction(action) && (spec.Actions[action].RequiresApproval || spec.Actions[action].VersionOf != admincommand.VersionCase || !spec.Actions[action].RequiresCase) {
			t.Fatalf("%s is not a case-fenced content action", action)
		}
	}
	for _, action := range []string{"RESOLVE_DISPUTE", "RECORD_DISPUTE_REMEDY"} {
		if !spec.Actions[action].RequiresApproval {
			t.Fatalf("%s must require independent approval", action)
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
