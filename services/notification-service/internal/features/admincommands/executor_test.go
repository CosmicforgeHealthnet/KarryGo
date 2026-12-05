package admincommands

import (
	"os"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/admincommand"
)

func TestNotificationDictionaryIsClosedAndCaseFenced(t *testing.T) {
	spec := Spec()
	if spec.Owner != "notification-service" || spec.Path() != "/internal/notification/v1/admin/commands" || len(spec.Actions) != 4 {
		t.Fatalf("dictionary drift: %#v", spec)
	}
	for _, action := range []string{"UPSERT_TEMPLATE", "DISABLE_TEMPLATE", "ENABLE_TEMPLATE"} {
		a := spec.Actions[action]
		if !a.RequiresCase || a.VersionOf != admincommand.VersionCase || a.SubjectKinds[0] != "template-catalogues" {
			t.Fatalf("%s is not a catalogue case action", action)
		}
	}
	if spec.Actions["RESEND_MESSAGE"].VersionOf != admincommand.VersionSubject {
		t.Fatal("resend is not version fenced on the message")
	}
}

func TestTemplateReferencesAndChannelsAreBounded(t *testing.T) {
	for ref, ok := range map[string]bool{"booking.matched:en-NG": true, "commerce.vendor.new_order:default": true, "x:yo": true, "Booking:en-NG": false, "booking.matched": false, "booking.matched:EN": false, "a:b:c": false, ":en-NG": false} {
		if _, _, got := splitTemplateRef(ref); got != ok {
			t.Errorf("%q: %v", ref, got)
		}
	}
	if channels, ok := parseChannels("push,email"); !ok || strings.Join(channels, ",") != "email,push" {
		t.Fatalf("channels: %v %v", channels, ok)
	}
	for _, bad := range []string{"sms", "push,push", "push,", "PUSH"} {
		if _, ok := parseChannels(bad); ok {
			t.Errorf("%q accepted", bad)
		}
	}
	if channels, ok := parseChannels(""); !ok || len(channels) != 3 {
		t.Fatal("default channels changed")
	}
}

func TestMigrationEmbedsSharedCommandLedgerVerbatim(t *testing.T) {
	raw, err := os.ReadFile("../../../migrations/015_admin_owner_controls.sql")
	if err != nil {
		t.Fatal(err)
	}
	body := string(raw)
	if !strings.Contains(body, "-- shared-template-sha256: "+admincommand.SchemaSHA256()+"\n") || !strings.HasSuffix(body, admincommand.Schema) {
		t.Fatal("migration 015 does not embed the shared command ledger verbatim")
	}
}
