package fulfilmentgroup

import (
	"testing"

	"cosmicforge/logistics/shared/go/commcontract"
)

func TestRiderChatFollowsTheDelivery(t *testing.T) {
	s := func(status VendorMissionStatus, staff string) riderChatState {
		return riderChatState{Status: status, StaffID: staff}
	}
	cases := []struct {
		name          string
		before, after riderChatState
		want          riderChatAction
	}{
		{"rider assigned", s(VendorMissionPlanned, ""), s(VendorMissionAssigned, "st_1"), riderChatOpenBoth},
		{"moving along keeps the chats", s(VendorMissionAssigned, "st_1"), s(VendorMissionOutForDelivery, "st_1"), riderChatNone},
		{"rider replaced", s(VendorMissionAssigned, "st_1"), s(VendorMissionAssigned, "st_2"), riderChatSwapRider},
		{"rider taken off", s(VendorMissionAssigned, "st_1"), s(VendorMissionPlanned, ""), riderChatRemoveRider},
		{"rider taken off mid-route", s(VendorMissionOutForDelivery, "st_1"), s(VendorMissionOutForDelivery, ""), riderChatRemoveRider},
		{"next rider after one was taken off", s(VendorMissionPlanned, ""), s(VendorMissionAssigned, "st_2"), riderChatOpenBoth},
		{"delivered", s(VendorMissionOutForDelivery, "st_1"), s(VendorMissionDelivered, "st_1"), riderChatCloseBoth},
		{"returned", s(VendorMissionReturnRequired, "st_1"), s(VendorMissionReturned, "st_1"), riderChatCloseBoth},
		{"handed to a Karryam rider", s(VendorMissionReadyForPickup, "st_1"), s(VendorMissionFailed, "st_1"), riderChatCloseBoth},
		{"failed before any rider", s(VendorMissionPlanned, ""), s(VendorMissionFailed, ""), riderChatNone},
		{"an unknown status counts as over", s(VendorMissionAssigned, "st_1"), s("SOMETHING_NEW", "st_1"), riderChatCloseBoth},
		{"still returning keeps the chats", s(VendorMissionOutForDelivery, "st_1"), s(VendorMissionReturnRequired, "st_1"), riderChatNone},
	}
	for _, c := range cases {
		if got := decideRiderChat(c.before, c.after); got != c.want {
			t.Errorf("%s: %d, want %d", c.name, got, c.want)
		}
	}
	if riderChatCloseReason(VendorMissionDelivered) != commcontract.CloseCompleted || riderChatCloseReason(VendorMissionFailed) != commcontract.CloseCancelled {
		t.Fatal("close reasons")
	}
}

func TestRiderChatNames(t *testing.T) {
	for _, c := range []struct{ brand, branch, rider, branchName string }{
		{"Mama Put", "Lekki", "Mama Put rider", "Mama Put - Lekki"},
		{"Mama Put", "Mama Put", "Mama Put rider", "Mama Put"},
		{"", "Lekki", "Lekki rider", "Lekki"},
		{"", "", "Your rider", "Vendor"},
		{"Call 08031234567", "Ikeja", "Your rider", "Ikeja"},
	} {
		if got := riderChatName(c.brand, c.branch); got != c.rider {
			t.Errorf("rider %q/%q = %q, want %q", c.brand, c.branch, got, c.rider)
		}
		if got := branchDisplayName(c.brand, c.branch); got != c.branchName {
			t.Errorf("branch %q/%q = %q, want %q", c.brand, c.branch, got, c.branchName)
		}
		for _, n := range []string{riderChatName(c.brand, c.branch), branchDisplayName(c.brand, c.branch)} {
			if _, err := commcontract.CleanDisplayName(n); err != nil {
				t.Errorf("%q would be refused by the chat contract: %v", n, err)
			}
		}
	}
	if deliveryTitle("vm_abc123def") != "Delivery #123DEF" {
		t.Fatal(deliveryTitle("vm_abc123def"))
	}
}
