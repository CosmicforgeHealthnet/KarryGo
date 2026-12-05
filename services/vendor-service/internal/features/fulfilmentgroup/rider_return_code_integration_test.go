package fulfilmentgroup

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/production"
)

type returnCodeScope struct{ branch string }

func (s returnCodeScope) ResolveScope(context.Context, string, string) (production.Scope, error) {
	return production.Scope{BranchIDs: []string{s.branch}}, nil
}

type returnCodeAuthority struct {
	calls   int
	request VendorHandoverRequest
}

func (a *returnCodeAuthority) VerifyPickup(context.Context, VendorHandoverRequest) (HandoverVerification, error) {
	return HandoverVerification{}, ErrHandoverUnavailable
}
func (a *returnCodeAuthority) VerifyReceiver(context.Context, VendorHandoverRequest) (HandoverVerification, error) {
	return HandoverVerification{}, ErrHandoverUnavailable
}
func (a *returnCodeAuthority) VerifyReturn(context.Context, VendorHandoverRequest) (HandoverVerification, error) {
	return HandoverVerification{}, ErrHandoverUnavailable
}
func (a *returnCodeAuthority) ReturnCode(_ context.Context, request VendorHandoverRequest) (RiderPickupCode, error) {
	a.calls++
	a.request = request
	return RiderPickupCode{ChallengeRef: "test-return-challenge", OTP: "test-return-code"}, nil
}

func TestIntegration_RiderReturnCodeIsBoundToAssignmentBranchAndStage(t *testing.T) {
	f := seedVendorDeliveryRuntime(t, 2)
	mission := assignFixtureRider(t, f, 0)
	authority := &returnCodeAuthority{}
	service := NewService(Options{Store: f.store, Production: production.NewService(production.Options{Scopes: returnCodeScope{f.branchID}}), Enabled: true, Handover: authority})
	actor := production.Actor{StaffID: f.riderStaffIDs[0], VendorID: f.businessID}
	ctx := context.Background()
	if _, err := service.RiderReturnCode(ctx, actor, mission.ID); !errors.Is(err, ErrConflict) {
		t.Fatalf("pre-return access error=%v", err)
	}
	runtime := advanceFixtureToPickupArrival(t, f, mission)
	for _, action := range []RiderAction{ActionCompletePickup, ActionStartReceiver, ActionArriveReceiver} {
		runtime = applyRuntimeAction(t, f, runtime.Mission, action)
	}
	request := RiderActionRequest{Action: ActionReceiverUnavailable, OperationRef: "return-code-unavailable", ExpectedVersion: runtime.Mission.Version, ReasonCode: "RECEIVER_UNAVAILABLE"}
	runtime, err := f.store.ApplyRiderAction(ctx, f.businessID, actor.StaffID, mission.ID, request, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	if _, err = service.RiderReturnCode(ctx, actor, mission.ID); !errors.Is(err, ErrConflict) {
		t.Fatalf("return not started access error=%v", err)
	}
	runtime = applyRuntimeAction(t, f, runtime.Mission, ActionStartReturn)
	other := actor
	other.StaffID = f.riderStaffIDs[1]
	if _, err = service.RiderReturnCode(ctx, other, mission.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other rider error=%v", err)
	}
	other = actor
	other.VendorID = "another-business"
	if _, err = service.RiderReturnCode(ctx, other, mission.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other tenant error=%v", err)
	}
	service.production = production.NewService(production.Options{Scopes: returnCodeScope{"another-branch"}})
	if _, err = service.RiderReturnCode(ctx, actor, mission.ID); !errors.Is(err, ErrForbidden) {
		t.Fatalf("other branch error=%v", err)
	}
	if authority.calls != 0 {
		t.Fatal("unauthorized access reached the credential authority")
	}
	service.production = production.NewService(production.Options{Scopes: returnCodeScope{f.branchID}})
	code, err := service.RiderReturnCode(ctx, actor, mission.ID)
	if err != nil || code.ChallengeRef != "test-return-challenge" || code.OTP == "" {
		t.Fatalf("assigned rider read error=%v", err)
	}
	if authority.calls != 1 || authority.request.MissionID != mission.ID || authority.request.BusinessID != f.businessID || authority.request.BranchID != f.branchID || authority.request.RiderStaffID != actor.StaffID {
		t.Fatal("return credential was not bound to the canonical rider mission")
	}
	applyRuntimeAction(t, f, runtime.Mission, ActionReturn)
	if _, err = service.RiderReturnCode(ctx, actor, mission.ID); !errors.Is(err, ErrConflict) {
		t.Fatalf("completed return access error=%v", err)
	}
	if authority.calls != 1 {
		t.Fatal("completed return read reached the credential authority")
	}
}
