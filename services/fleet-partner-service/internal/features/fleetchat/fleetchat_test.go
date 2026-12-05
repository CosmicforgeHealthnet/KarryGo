package fleetchat

import (
	"context"
	"testing"
)

func TestPhases(t *testing.T) {
	for status, want := range map[string]Phase{
		"CREATED": NotYet, "PENDING_PROVIDER_RESPONSE": NotYet,
		"ACCEPTED": Open, "READY_FOR_EXECUTION": Open, "EXECUTION_START_PENDING": Open, "IN_PROGRESS": Open, "RECONCILIATION_REQUIRED": Open,
		"COMPLETED": Closed, "CANCELLED": Closed, "DECLINED": Closed, "EXPIRED": Closed, "REASSIGNMENT_REQUIRED": Closed,
		"SOMETHING_NEW": Closed,
	} {
		if got := PhaseOf(status); got != want {
			t.Errorf("%s: %v, want %v", status, got, want)
		}
	}
	if closeReason("COMPLETED") != "COMPLETED" || closeReason("REASSIGNMENT_REQUIRED") != "CANCELLED" {
		t.Fatal("close reasons")
	}
}

// Moves that open or close nothing never touch the database (a nil querier
// would panic if they did).
func TestMovesWithoutAChatChangeDoNothing(t *testing.T) {
	ctx := context.Background()
	for name, m := range map[string]Move{
		"unknown service":        {SourceService: "SPACESHIP", From: "PENDING_PROVIDER_RESPONSE", To: "ACCEPTED"},
		"taxi still open":        {SourceService: "TAXI", From: "ACCEPTED", To: "IN_PROGRESS"},
		"still open":             {SourceService: "DISPATCH", From: "ACCEPTED", To: "IN_PROGRESS"},
		"declined before accept": {SourceService: "DISPATCH", From: "PENDING_PROVIDER_RESPONSE", To: "DECLINED"},
		"already closed":         {SourceService: "DISPATCH", From: "COMPLETED", To: "CANCELLED"},
		"no driver yet":          {SourceService: "DISPATCH", AssignmentID: "fpa_1", OrganizationID: "org_1", From: "PENDING_PROVIDER_RESPONSE", To: "ACCEPTED"},
	} {
		if err := Append(ctx, nil, m); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func TestNamesAndTitles(t *testing.T) {
	if CompanyName("Swift Riders", "Swift Riders Logistics Ltd") != "Swift Riders" || CompanyName("", "Swift Ltd") != "Swift Ltd" || CompanyName("", "") != "Fleet" {
		t.Fatal("company name")
	}
	if CompanyName("08031234567", "Real Name Ltd") != "Real Name Ltd" {
		t.Fatal("a phone number is never a chat name")
	}
	if Title("fpa_01HZX9ABCDEF") != "Job #ABCDEF" {
		t.Fatalf("title %q", Title("fpa_01HZX9ABCDEF"))
	}
}
