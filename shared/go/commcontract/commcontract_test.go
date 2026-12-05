package commcontract

import "testing"

func vendorChat() ThreadOpened {
	return ThreadOpened{
		Kind: KindCustomerVendor, SourceRef: "vord_1001", Title: "Order #1001",
		Participants: []Participant{
			{Slot: SlotCustomer, ActorType: ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"},
			{Slot: SlotVendor, ActorType: ActorVendorBranch, ActorID: "br_1", DisplayName: "Mama Put - Lekki"},
		},
	}
}

func TestThreadOpenedValidate(t *testing.T) {
	if _, err := vendorChat().Validate(); err != nil {
		t.Fatalf("valid thread refused: %v", err)
	}
	cases := map[string]func(*ThreadOpened){
		"unknown kind":        func(o *ThreadOpened) { o.Kind = "CUSTOMER_STRANGER" },
		"bad source ref":      func(o *ThreadOpened) { o.SourceRef = "has space" },
		"empty source ref":    func(o *ThreadOpened) { o.SourceRef = "" },
		"missing participant": func(o *ThreadOpened) { o.Participants = o.Participants[:1] },
		"extra participant": func(o *ThreadOpened) {
			o.Participants = append(o.Participants, Participant{Slot: SlotRider, ActorType: ActorDispatch, ActorID: "r1", DisplayName: "R"})
		},
		"duplicate slot":       func(o *ThreadOpened) { o.Participants[1] = o.Participants[0] },
		"wrong actor for slot": func(o *ThreadOpened) { o.Participants[1].ActorType = ActorDispatch },
		"slot not in kind":     func(o *ThreadOpened) { o.Participants[1].Slot = SlotRider },
		"bad actor id":         func(o *ThreadOpened) { o.Participants[0].ActorID = "a/b" },
		"phone as name":        func(o *ThreadOpened) { o.Participants[0].DisplayName = "Ada 0803 123 4567" },
		"intl phone as name":   func(o *ThreadOpened) { o.Participants[0].DisplayName = "+234 803 123 4567" },
		"email as name":        func(o *ThreadOpened) { o.Participants[0].DisplayName = "ada@example.com" },
		"blank name":           func(o *ThreadOpened) { o.Participants[0].DisplayName = "   " },
		"control char in name": func(o *ThreadOpened) { o.Participants[0].DisplayName = "Ada\u0000" },
		"long title": func(o *ThreadOpened) {
			o.Title = "123456789012345678901234567890123456789012345678901234567890123456789012345678901"
		},
	}
	for name, mutate := range cases {
		o := vendorChat()
		o.Participants = append([]Participant(nil), o.Participants...)
		mutate(&o)
		if _, err := o.Validate(); err == nil {
			t.Errorf("%s: accepted, want refused", name)
		}
	}
}

func TestSameAccountCannotHoldTwoSlots(t *testing.T) {
	// A vendor's own rider is a vendor_rider, never the branch, so the only way
	// to collide is the same type and id in two slots of one kind.
	o := ThreadOpened{Kind: KindFleetDriver, SourceRef: "fleet_1", Participants: []Participant{
		{Slot: SlotManager, ActorType: ActorFleetManager, ActorID: "x", DisplayName: "M"},
		{Slot: SlotDriver, ActorType: ActorTruck, ActorID: "x", DisplayName: "D"},
	}}
	if _, err := o.Validate(); err != nil {
		t.Fatalf("different actor types with the same id are different accounts: %v", err)
	}
}

func TestProducersAreScopedToTheirKinds(t *testing.T) {
	spec, _ := Spec(KindCustomerVendor)
	if !spec.MayProduce("vendor-service") || spec.MayProduce("driver-taxi-service") {
		t.Fatal("only vendor-service may drive customer-vendor chats")
	}
	spec, _ = Spec(KindCustomerDriver)
	if spec.MayProduce("vendor-service") {
		t.Fatal("vendor-service must not drive customer-driver chats")
	}
}

func TestDisplayNamesThatAreNotPhones(t *testing.T) {
	for _, name := range []string{"Ada", "Mama Put - Lekki", "Shop 24", "Branch 2 (Ikeja)", "Tunde O."} {
		if _, err := CleanDisplayName(name); err != nil {
			t.Errorf("%q refused: %v", name, err)
		}
	}
}

func TestCloseValidate(t *testing.T) {
	if _, err := (ThreadClosed{Kind: KindCustomerVendor, SourceRef: "o1", Reason: CloseCompleted}).Validate(); err != nil {
		t.Fatal(err)
	}
	if _, err := (ThreadClosed{Kind: KindCustomerVendor, SourceRef: "o1", Reason: "MAYBE"}).Validate(); err == nil {
		t.Fatal("unknown reason accepted")
	}
}

func TestParticipantSetValidate(t *testing.T) {
	ok := ParticipantSet{Kind: KindCustomerRider, SourceRef: "d1", Participant: Participant{Slot: SlotRider, ActorType: ActorDispatch, ActorID: "r2", DisplayName: "Sola"}}
	if _, err := ok.Validate(); err != nil {
		t.Fatal(err)
	}
	bad := ok
	bad.Participant.ActorType = ActorCustomer
	if _, err := bad.Validate(); err == nil {
		t.Fatal("customer accepted as rider")
	}
}

func TestExternalIDKeepsTypesApart(t *testing.T) {
	if ExternalID(ActorCustomer, "1") == ExternalID(ActorTaxi, "1") {
		t.Fatal("ids of different account types collide")
	}
}
