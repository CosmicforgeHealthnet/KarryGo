package admincommand

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/adminowner"
	"github.com/google/uuid"
)

// No owner action requires a second approval (owner decision 2026-12-05):
// the HQ staff member holding the Centralized Admin permission runs it
// directly. An approval is still accepted when carried, and must be well formed.
func TestNoOwnerActionRequiresASecondApproval(t *testing.T) {
	for _, spec := range Specs() {
		for name, action := range spec.Actions {
			if action.RequiresApproval {
				t.Errorf("%s %s requires a second approval", spec.Owner, name)
			}
		}
	}
	now := time.Now().UTC()
	wallet := WalletSpec()
	adjust := Command{ContractVersion: wallet.Contract, OperationID: uuid.NewString(), SubjectKind: "wallet-holders", SubjectID: uuid.NewString(), Action: "ADJUST_WALLET", ExpectedVersion: 1, IdempotencyKey: "k-1", ReasonCode: "GOODWILL_CREDIT", Params: map[string]string{"direction": "CREDIT", "amount_minor": "50000"}, RequestedAt: now}
	if _, err := adjust.Validate(wallet, now); err != nil {
		t.Fatalf("adjustment without an approval refused: %v", err)
	}
	carried := adjust
	carried.Approval = &Approval{ApprovalID: uuid.NewString(), ApproverRef: "hq-approver", IntentDigest: strings.Repeat("b", 64), ApprovedAt: now}
	if _, err := carried.Validate(wallet, now); err != nil {
		t.Fatalf("adjustment carrying an approval refused: %v", err)
	}
	carried.Approval = &Approval{ApprovalID: "not-a-uuid", ApproverRef: "hq-approver", IntentDigest: strings.Repeat("b", 64), ApprovedAt: now}
	if _, err := carried.Validate(wallet, now); !errors.Is(err, ErrInvalid) {
		t.Fatal("malformed carried approval accepted")
	}
	for name, mutate := range map[string]func(*Command){
		"zero-padded amount":  func(c *Command) { c.Params["amount_minor"] = "0050" },
		"negative amount":     func(c *Command) { c.Params["amount_minor"] = "-5" },
		"unknown direction":   func(c *Command) { c.Params["direction"] = "SET" },
		"organization wallet": func(c *Command) { c.SubjectKind = "organization-wallets" },
	} {
		c := adjust
		c.Params = map[string]string{"direction": "CREDIT", "amount_minor": "50000"}
		mutate(&c)
		if _, err := c.Validate(wallet, now); !errors.Is(err, ErrInvalid) {
			t.Fatalf("%s accepted", name)
		}
	}
}

// Every wallet, support and notification resource fits the pinned snapshot
// caps (16 dimensions, 16 counters, 16 references) and every command subject
// kind is an enrolled resource of its owner.
func TestHQControlResourcesFitTheSnapshotCaps(t *testing.T) {
	for _, owner := range []string{"payment-wallet-service", "support-dispute-service", "notification-service"} {
		profile, ok := adminowner.ForOwner(owner)
		if !ok {
			t.Fatalf("%s has no resource profile", owner)
		}
		for kind, d := range profile.Definitions {
			if len(d.Dimensions) > 16 || len(d.Counters) > 16 || len(d.References) > 16 {
				t.Errorf("%s/%s: %d dimensions, %d counters, %d references", owner, kind, len(d.Dimensions), len(d.Counters), len(d.References))
			}
		}
		spec, _ := ForOwner(owner)
		for _, kind := range spec.SubjectKinds() {
			if _, ok := spec.SubjectContract(kind); !ok {
				t.Errorf("%s command subject %s is not an enrolled resource", owner, kind)
			}
		}
	}
}

// A near-limit help article and a full template both fit the Bridge
// submission envelope and validate against their owner dictionary.
func TestHelpArticleAndTemplateSubmissionsFitTheEnvelope(t *testing.T) {
	now := time.Now().UTC()
	body := strings.TrimSpace(strings.Repeat("How do refunds work? <b>&</b> \"quoted\".\n", 140))
	cases := []struct {
		spec          Spec
		kind, subject string
		caseRef       string
		action        string
		params        map[string]string
	}{
		{SupportSpec(), "help-centres", "karryam", uuid.NewString(), "CREATE_HELP_ARTICLE", map[string]string{"title": strings.Repeat("t", 200), "body": body, "audience": "CUSTOMER", "category_code": "payments", "sort_order": "10"}},
		{SupportSpec(), "help-centres", "karryam", "payments", "CREATE_HELP_CATEGORY", map[string]string{"name": "Payments", "description": strings.Repeat("d", 280), "sort_order": "1"}},
		{NotificationSpec(), "template-catalogues", "karryam", "booking.matched:en-NG", "UPSERT_TEMPLATE", map[string]string{"title": strings.Repeat("t", 200), "body": strings.TrimSpace(strings.Repeat("Your {{service}} is on the way.\n", 120)), "channels": "push,email,websocket,in_app"}},
	}
	for _, tc := range cases {
		submission := Submission{ContractVersion: tc.spec.Contract, OperationID: uuid.NewString(), SubjectKind: tc.kind, SubjectID: tc.subject, CaseRef: tc.caseRef, Action: tc.action, IdempotencyKey: uuid.NewString(), ReasonCode: "CONTENT_UPDATE", Params: tc.params, RequestedAt: now}
		raw, err := json.Marshal(submission)
		if err != nil {
			t.Fatal(err)
		}
		decoded, err := DecodeSubmission(raw)
		if err != nil {
			t.Fatalf("%s (%d bytes) does not fit the submission envelope: %v", tc.action, len(raw), err)
		}
		command := decoded.Command()
		if _, err := command.Validate(tc.spec, now); err != nil {
			t.Fatalf("%s invalid: %v", tc.action, err)
		}
		raw, _ = json.Marshal(command)
		if _, err := DecodeCommand(raw); err != nil {
			t.Fatalf("%s does not fit the owner envelope: %v", tc.action, err)
		}
	}
	if _, err := (Command{ContractVersion: SupportSpec().Contract, OperationID: uuid.NewString(), SubjectKind: "help-centres", SubjectID: "karryam", CaseRef: uuid.NewString(), Action: "CREATE_HELP_ARTICLE", IdempotencyKey: "k", ReasonCode: "CONTENT_UPDATE", Params: map[string]string{"title": "T"}, RequestedAt: now}).Validate(SupportSpec(), now); !errors.Is(err, ErrInvalid) {
		t.Fatal("article created without a body")
	}
}
