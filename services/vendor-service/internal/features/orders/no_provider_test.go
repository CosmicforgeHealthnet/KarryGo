package orders

import (
	"encoding/json"
	"testing"
)

func TestRefundPolicyNoProviderBeforePreparationRefundsEverything(t *testing.T) {
	order := refundTestOrder()
	order.Domain = "FOOD"
	d, err := EvaluateCommerceRefundPolicy(RefundPolicyInput{Trigger: RefundTriggerNoProvider, Order: order, PreviousStatus: VendorStatusAccepted, MaxAuthorizedMinor: 7_500})
	if err != nil {
		t.Fatal(err)
	}
	if !d.Automatic || d.SupportRequired || d.Action != RefundActionAllocation || d.CustomerRefundMinor != 7_500 ||
		d.ReasonCode != "NO_PROVIDER_PREPARATION_NOT_STARTED" {
		t.Fatalf("decision=%+v", d)
	}
}

func TestRefundPolicyNoProviderAfterPreparationGoesToSupport(t *testing.T) {
	d, err := EvaluateCommerceRefundPolicy(RefundPolicyInput{Trigger: RefundTriggerNoProvider, Order: refundTestOrder(), PreviousStatus: VendorStatusPreparing, MaxAuthorizedMinor: 7_500})
	if err != nil || !d.SupportRequired || d.Automatic || d.OutputMinor() != 0 || d.ReasonCode != "NO_PROVIDER_AFTER_PREPARATION" {
		t.Fatalf("decision=%+v err=%v", d, err)
	}
}

func TestTerminalRefundTriggers(t *testing.T) {
	for trigger, want := range map[RefundPolicyTrigger]bool{
		RefundTriggerVendorCancelled: true, RefundTriggerVendorRejected: true, RefundTriggerNoProvider: true,
		RefundTriggerDeliveryFailure: false, RefundTriggerItemUnavailable: false,
	} {
		if got := terminalRefundTrigger(trigger); got != want {
			t.Fatalf("terminalRefundTrigger(%s) = %v, want %v", trigger, got, want)
		}
	}
}

func TestParseDeliveryFailurePayloadAcceptsNoProvider(t *testing.T) {
	raw, _ := json.Marshal(map[string]any{"financial_policy": DeliveryFailureNoProvider})
	payload, err := parseDeliveryFailurePayload(raw)
	if err != nil || payload.Policy != DeliveryFailureNoProvider {
		t.Fatalf("payload=%+v err=%v", payload, err)
	}
	if _, err = parseDeliveryFailurePayload(json.RawMessage(`{"financial_policy":"MADE_UP"}`)); err == nil {
		t.Fatal("unknown policy accepted")
	}
}

func TestNoProviderNoticeDependsOnPreparation(t *testing.T) {
	cases := []struct {
		reason   string
		previous VendorStatus
		want     string
	}{
		{ReasonNoProviderFound, VendorStatusAccepted, ActionNoProvider},
		{ReasonReplacementNotFound, VendorStatusAccepted, ActionNoProvider},
		{ReasonReplacementNotFound, VendorStatusPreparing, ActionProviderLost},
		{ReasonReplacementNotFound, VendorStatusReadyForPickup, ActionProviderLost},
	}
	for _, tc := range cases {
		if got := noProviderNotice(tc.reason, tc.previous); got != tc.want {
			t.Fatalf("noProviderNotice(%s, %s) = %s, want %s", tc.reason, tc.previous, got, tc.want)
		}
	}
}
