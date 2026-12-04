package app

import (
	"cosmicforge/logistics/shared/go/auth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	governanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/usecases"
	integrationsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
)

// AccessSigner builds the Fleet access-token signer. With JWT_ISSUER and/or
// JWT_AUDIENCE configured the signer stamps them on every token it issues
// and requires them on every token it verifies (spec 64.1); empty values
// leave the claim unchecked.
func AccessSigner(cfg config.Config) *auth.TokenSigner {
	return auth.NewTokenSigner(cfg.AccessTokenSecret).WithIssuerAudience(cfg.JWTIssuer, cfg.JWTAudience)
}

// SecurityObserverOptions wires the tenant-route security observer.
func (c *Components) SecurityObserverOptions(cfg config.Config) *middleware.SecurityObserverOptions {
	if c == nil || c.SecurityEvents == nil {
		return nil
	}
	return &middleware.SecurityObserverOptions{Events: c.SecurityEvents, Audit: audit.NewRecorder(), Pool: c.Pool, ContactSecret: cfg.ContactSecret}
}

// FieldEncryptionTargets lists every column sealed with field encryption, for
// the backfill (cmd/fieldcrypto-backfill): it seals legacy plaintext (and the
// legacy single-key webhook format) and re-wraps values sealed under a
// retired key id.
func FieldEncryptionTargets(cfg config.Config) []fieldcrypto.Target {
	legacyWebhook := func(stored []byte) ([]byte, error) {
		plain, err := integrationsmodels.DecryptLegacySecret(cfg.WebhookSecretEncryptionKey, stored)
		return []byte(plain), err
	}
	return []fieldcrypto.Target{
		{Table: "fleet_partner_idempotency_keys", Column: "response_body", KeyColumns: []string{"organization_id", "endpoint", "idempotency_key"}, Location: idempotency.ResponseBodyLocation},
		{Table: "fleet_partner_webhook_subscriptions", Column: "secret_ciphertext", KeyColumns: []string{"id"}, Location: integrationsmodels.WebhookSecretLocation, Legacy: legacyWebhook},
		{Table: "fleet_partner_webhook_subscriptions", Column: "previous_secret_ciphertext", KeyColumns: []string{"id"}, Location: integrationsmodels.WebhookSecretLocation, Legacy: legacyWebhook},
		{Table: "fleet_partner_workforce_restricted_notes", Column: "note_sealed", KeyColumns: []string{"id"}, Text: true, Location: governanceusecases.RestrictedNoteLocation},
	}
}
