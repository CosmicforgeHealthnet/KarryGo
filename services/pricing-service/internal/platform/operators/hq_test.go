package operators

import (
	"context"
	"errors"
	"testing"
)

func TestWithHQApprovalAcceptsOnlyTheBridgeAndAnotherApprover(t *testing.T) {
	const id = "0b6f4c2e-9d0a-4f43-8a65-3c1f6f3f7a11"
	ctx, err := WithHQApproval(context.Background(), HQCaller, "hq-requester", id, "hq-approver")
	if err != nil {
		t.Fatal(err)
	}
	got, ok := HQApprovalFrom(ctx)
	if !ok || got.ID != id || got.Approver != "hq-approver" {
		t.Fatalf("approval not carried: %#v %v", got, ok)
	}
	none, err := WithHQApproval(context.Background(), HQCaller, "hq-requester", "", "")
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := HQApprovalFrom(none); ok {
		t.Fatal("absent approval must not be carried")
	}
	if !HQAuthorized(none) || !HQAuthorized(ctx) {
		t.Fatal("a bridge request is HQ-authorized with or without an approval")
	}
	if cli, err := WithHQApproval(context.Background(), "pricing-ops-cli", "ada", "", ""); err != nil || HQAuthorized(cli) {
		t.Fatalf("an ops CLI request must use the operator register: %v", err)
	}
	for name, c := range map[string][4]string{
		"other caller":     {"pricing-ops-cli", "hq-requester", id, "hq-approver"},
		"self approval":    {HQCaller, "hq-requester", id, "hq-requester"},
		"non-uuid id":      {HQCaller, "hq-requester", "approval-1", "hq-approver"},
		"upper-case uuid":  {HQCaller, "hq-requester", "0B6F4C2E-9D0A-4F43-8A65-3C1F6F3F7A11", "hq-approver"},
		"missing approver": {HQCaller, "hq-requester", id, ""},
		"missing actor":    {HQCaller, "", id, "hq-approver"},
	} {
		if _, err := WithHQApproval(context.Background(), c[0], c[1], c[2], c[3]); !errors.Is(err, ErrInvalidHQApproval) {
			t.Errorf("%s: err = %v, want ErrInvalidHQApproval", name, err)
		}
	}
}
