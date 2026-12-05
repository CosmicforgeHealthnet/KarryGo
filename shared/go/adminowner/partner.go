package adminowner

// PartnerProfile is the minimized partner-web-service owner contract (KG4):
// partner API accounts and their API key metadata. Business email, phone,
// address, logos, key hashes, webhook secrets and session tokens are never
// disclosed. An account label is its bounded business name; a key is
// identified by its public prefix only.
func PartnerProfile() Profile {
	contract := "partner.admin-resources.v1"
	return Profile{Owner: "partner-web-service", Domain: "partner", Prefix: "PARTNER", Path: "/internal/partner/v1/admin", Definitions: map[string]Definition{
		"accounts": {Kind: "accounts", Capability: "partner.accounts.read", SourceContract: contract, Dimensions: []string{"plan", "pre_suspension_status", "platform_suspension_reason"}, Counters: []string{"active_api_keys", "active_webhooks", "active_sessions", "bookings_total"}, References: []string{}, Label: true},
		"api-keys": {Kind: "api-keys", Capability: "partner.api_keys.read", SourceContract: contract, Dimensions: []string{"environment", "key_prefix", "expires_at", "last_used_at", "revoked_at", "revoked_by_platform"}, Counters: []string{"permissions"}, References: []string{"partner"}},
	}}
}
