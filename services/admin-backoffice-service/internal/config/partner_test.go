package config

import "testing"

func TestPartnerCommandsDefaultDisabledAndNeedBothWriteFlags(t *testing.T) {
	t.Setenv("ADMIN_PARTNER_WRITES_ENABLED", "")
	t.Setenv("ADMIN_REMOTE_WRITES_ENABLED", "")
	flags := loadDomainFlags()
	if flags.PartnerWrites || flags.WriteFamilyRequested("partner.admin.command.execute") {
		t.Fatal("Partner writes enabled by default")
	}
	t.Setenv("ADMIN_PARTNER_WRITES_ENABLED", "true")
	if loadDomainFlags().WriteFamilyRequested("partner.admin.command.execute") {
		t.Fatal("Partner flag bypassed the global write gate")
	}
	t.Setenv("ADMIN_REMOTE_WRITES_ENABLED", "true")
	if !loadDomainFlags().WriteFamilyRequested("partner.admin.command.execute") {
		t.Fatal("explicit Partner and global write flags did not request the family")
	}
}
