package commercemission

import (
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/commercequote"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
)

func TestTripProgressStageFollowsTheRiderTrip(t *testing.T) {
	for status, want := range map[string]int{
		"assigned": tripStageAssigned, "en_route_pickup": tripStageAssigned,
		"arrived_pickup": tripStageArrived, "in_progress": tripStagePickedUp,
		"proof_submitted": tripStagePickedUp, "completed": tripStageCompleted,
		"cancelled": tripStageNone, "failed": tripStageNone, "": tripStageNone,
	} {
		if got := tripProgressStage(status); got != want {
			t.Fatalf("trip %q -> stage %d, want %d", status, got, want)
		}
	}
}

// The recovery worker used to re-record the same rider on every pass, bumping
// the mission version and re-sending PROVIDER_ASSIGNED to Vendor every ten
// seconds forever. An assignment already recorded is left alone.
func TestRecoveryDoesNotReassignAnAlreadyAssignedMission(t *testing.T) {
	fact := runtimeFact{State: "ASSIGNED", ProviderID: "p1", MissionProviderID: "p1", ReplacementState: "NONE"}
	if !assignmentAlreadyRecorded(fact) {
		t.Fatal("an assigned mission without a trip yet was re-assigned")
	}
	fact.State, fact.TripID, fact.MissionTripID = "IN_TRANSIT", "t1", "t1"
	if !assignmentAlreadyRecorded(fact) {
		t.Fatal("an in-transit mission was re-assigned")
	}
	for name, mutate := range map[string]func(*runtimeFact){
		"still searching":   func(f *runtimeFact) { f.State = "SEARCHING" },
		"different rider":   func(f *runtimeFact) { f.ProviderID = "p2" },
		"new trip":          func(f *runtimeFact) { f.TripID = "t2" },
		"replacement":       func(f *runtimeFact) { f.ReplacementState = "MATCHING" },
		"no recorded rider": func(f *runtimeFact) { f.MissionProviderID = "" },
	} {
		candidate := fact
		mutate(&candidate)
		if assignmentAlreadyRecorded(candidate) {
			t.Fatalf("%s: real assignment work was skipped", name)
		}
	}
}

func TestRiderDisplayIsLimited(t *testing.T) {
	if got := riderFirstName("  Bisi  Adeyemi Rider "); got != "Bisi" {
		t.Fatalf("first name %q", got)
	}
	if got := maskContact("+2348077770002"); got != "+234******0002" {
		t.Fatalf("masked contact %q", got)
	}
	if got := maskContact("12345"); got != "" {
		t.Fatalf("a short number must not be partially published: %q", got)
	}
	if got := vehicleLabel("Red", "Honda", "", " KJA123XY "); got != "Red Honda (KJA123XY)" {
		t.Fatalf("vehicle %q", got)
	}
	if got := vehicleLabel("", "", "", ""); got != "" {
		t.Fatalf("empty vehicle %q", got)
	}
	if !riderDisplayStates["ASSIGNED"] || !riderDisplayStates["IN_TRANSIT"] || riderDisplayStates["COMPLETED"] || riderDisplayStates["SEARCHING"] {
		t.Fatal("rider display must be limited to an active delivery")
	}
}

// A route quote that honoured one approved checkout quote cannot be spent on
// a mission naming a different approved quote, or none.
func TestMissionMustNameTheSameApprovedQuoteAsItsRouteQuote(t *testing.T) {
	now := time.Now().UTC()
	approved := &dispatchcommerce.ApprovedQuote{QuoteID: "dq_1", QuoteReference: "vfq_1", QuoteRevision: 1, FeeMinor: 124250, Currency: "NGN"}
	plan := dispatchcommerce.PlanBinding{PlanRef: "plan-1", PlanVersion: 1, PlanFingerprint: "fp", MissionSlotRef: "slot-1"}
	quoted := dispatchcommerce.QuoteRequest{QuoteReference: "op-route-v1", Mode: dispatchcommerce.ModeBalanced, Plan: &plan, ApprovedQuote: approved, Currency: "NGN"}
	snapshot, _ := json.Marshal(quoted)
	record := commercequote.MultiStopRecord{QuoteReference: "op-route-v1", Revision: 1, RequestFingerprint: "rfp", RequestSnapshot: snapshot, Serviceable: true, ExpiresAt: now.Add(time.Minute)}
	request := dispatchcommerce.MissionCreateRequest{Plan: plan, Mode: dispatchcommerce.ModeBalanced, ApprovedQuote: approved,
		Quote: dispatchcommerce.QuoteBinding{QuoteReference: "op-route-v1", QuoteRevision: 1, QuoteFingerprint: "rfp"}}
	if err := verifyMissionQuote(request, record, now); err != nil {
		t.Fatalf("matching approved quote refused: %v", err)
	}
	request.ApprovedQuote = nil
	if err := verifyMissionQuote(request, record, now); err == nil {
		t.Fatal("a mission dropped the approved quote its route quote honoured")
	}
	other := *approved
	other.FeeMinor = 1
	request.ApprovedQuote = &other
	if err := verifyMissionQuote(request, record, now); err == nil {
		t.Fatal("a mission named a different approved fee")
	}
}
