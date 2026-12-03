package config

import (
	"fmt"
	"os"
	"time"
)

// Section 67 is the environment contract. The service predates it and uses
// FLEET_PARTNER_* (and some unprefixed) names; the environment-naming ADR in docs/adr records why those
// names stay. Every Section 67 name is nevertheless accepted: an operator
// following the specification can set the spec name and it takes effect.
//
// A spec name wins over the legacy name when both are set, because the spec
// is the binding contract and the legacy name is the compatibility path.

// section67Aliases maps a Section 67 variable to the existing variable that
// carries the same setting. Values are copied verbatim, so the existing
// parser (and its validation) applies unchanged.
var section67Aliases = []struct{ spec, legacy string }{
	{"SHUTDOWN_TIMEOUT", "FLEET_PARTNER_SHUTDOWN_TIMEOUT"},
	{"REQUEST_BODY_MAX_BYTES", "FLEET_PARTNER_MAX_REQUEST_BODY_BYTES"},
	{"TRUSTED_PROXY_CIDRS", "FLEET_PARTNER_TRUSTED_PROXIES"},
	{"DATABASE_URL", "FLEET_PARTNER_DATABASE_URL"},
	{"DB_MAX_CONNS", "FLEET_PARTNER_DATABASE_MAX_OPEN_CONNECTIONS"},
	{"DB_MIN_CONNS", "FLEET_PARTNER_DATABASE_MAX_IDLE_CONNECTIONS"},
	{"DB_MAX_CONN_LIFETIME", "FLEET_PARTNER_DATABASE_CONNECTION_MAX_LIFETIME"},
	{"DB_MIGRATIONS_ENABLED", "MIGRATION"},
	{"STEP_UP_MAX_AGE", "FLEET_PARTNER_STEP_UP_TTL"},
	{"DISPATCH_SERVICE_URL", "FLEET_PARTNER_DISPATCH_SERVICE_BASE_URL"},
	{"TAXI_SERVICE_URL", "FLEET_PARTNER_TAXI_SERVICE_BASE_URL"},
	{"HAULING_SERVICE_URL", "FLEET_PARTNER_HAULING_SERVICE_BASE_URL"},
	{"WALLET_SERVICE_URL", "FLEET_PARTNER_PAYMENT_WALLET_SERVICE_BASE_URL"},
	{"NOTIFICATION_SERVICE_URL", "FLEET_PARTNER_NOTIFICATION_SERVICE_BASE_URL"},
	{"MEDIA_SERVICE_URL", "FLEET_PARTNER_MEDIA_FILE_SERVICE_BASE_URL"},
	{"VERIFICATION_SERVICE_URL", "FLEET_PARTNER_VERIFICATION_COMPLIANCE_SERVICE_BASE_URL"},
	{"SUPPORT_SERVICE_URL", "FLEET_PARTNER_SUPPORT_DISPUTE_SERVICE_BASE_URL"},
	{"ANALYTICS_SERVICE_URL", "FLEET_PARTNER_ANALYTICS_SERVICE_BASE_URL"},
	{"ADMIN_SERVICE_URL", "FLEET_PARTNER_ADMIN_BACKOFFICE_SERVICE_BASE_URL"},
	{"OUTBOX_POLL_INTERVAL", "FLEET_PARTNER_OUTBOX_POLL_INTERVAL"},
	{"JOB_LEASE_DURATION", "FLEET_PARTNER_JOB_LEASE_DURATION"},
	{"JOB_HEARTBEAT_INTERVAL", "FLEET_PARTNER_JOB_HEARTBEAT_INTERVAL"},
	{"ASSIGNMENT_EXPIRY_INTERVAL", "FLEET_ASSIGNMENT_EXPIRY_INTERVAL_SECONDS"},
	{"LOCATION_FRESHNESS_THRESHOLD", "FLEET_MARKETPLACE_PROJECTION_STALE_AFTER_SECONDS"},
	{"TRIP_RECONCILIATION_INTERVAL", "FLEET_MARKETPLACE_RECONCILE_INTERVAL_SECONDS"},
	{"WALLET_ALLOCATION_KILL_SWITCH", "FLEET_COMPANY_WALLET_KILL_SWITCH"},
	{"WALLET_STALE_AFTER", "FLEET_COMPANY_WALLET_STALE_SECONDS"},
	{"WALLET_RECONCILIATION_INTERVAL", "FLEET_COMPANY_WALLET_WORKER_INTERVAL_SECONDS"},
	{"LOG_LEVEL", "FLEET_PARTNER_LOG_LEVEL"},
	{"METRICS_AUTH_TOKEN", "FLEET_PARTNER_METRICS_AUTH_TOKEN"},
	{"FEATURE_PROVIDER_SUBWALLETS", "PROVIDER_SUBWALLET_ENABLED"},
	{"FEATURE_PRIVATE_OPERATIONS", "ORDERS_ENABLED"},
	{"FEATURE_WAREHOUSE", "WAREHOUSES_ENABLED"},
}

// durationSecondsLegacy lists legacy names that are integer seconds while the
// spec name is a Go duration ("60s", "2m"). The alias converts.
var durationSecondsLegacy = map[string]bool{
	"FLEET_ASSIGNMENT_EXPIRY_INTERVAL_SECONDS":         true,
	"FLEET_MARKETPLACE_PROJECTION_STALE_AFTER_SECONDS": true,
	"FLEET_MARKETPLACE_RECONCILE_INTERVAL_SECONDS":     true,
	"FLEET_COMPANY_WALLET_STALE_SECONDS":               true,
	"FLEET_COMPANY_WALLET_WORKER_INTERVAL_SECONDS":     true,
}

// applySection67Aliases copies each set Section 67 variable onto its legacy
// name. It returns the problems found (a spec duration that does not parse),
// which Load reports as configuration errors rather than ignoring.
func applySection67Aliases() []string {
	var problems []string
	for _, a := range section67Aliases {
		value, ok := os.LookupEnv(a.spec)
		if !ok || value == "" || a.spec == a.legacy {
			continue
		}
		if durationSecondsLegacy[a.legacy] {
			d, err := time.ParseDuration(value)
			if err != nil {
				problems = append(problems, fmt.Sprintf("%s must be a duration such as 60s", a.spec))
				continue
			}
			value = fmt.Sprintf("%d", int(d/time.Second))
		}
		_ = os.Setenv(a.legacy, value)
	}
	return problems
}

// Section67 holds the Section 67 settings that had no equivalent before.
// Each one is read by real code; none is accepted only to be listed.
type Section67 struct {
	// ServiceNameOverride is SERVICE_NAME. The service identity is fixed
	// (events, HMAC caller name); a different value is a deployment error.
	ServiceNameOverride string
	// PublicBasePath / InternalBasePath are fixed by ADR-003. They are
	// accepted so a deployment can assert them; a different value fails.
	PublicBasePath   string
	InternalBasePath string

	// DBStatementTimeout bounds every SQL statement on the runtime pool
	// (migrations lift it inside their own transaction).
	DBStatementTimeout time.Duration
	// DBMigrationLockID is the advisory lock that serializes migration runs
	// across replicas.
	DBMigrationLockID int64

	// PricingEngineMode is external_policy_reference or disabled. Fleet never
	// computes a fare, commission or subscription charge (Section 72): with
	// either value Fleet only stores amounts supplied by an approved source
	// with their reference. It is a startup assertion that no in-service
	// formula is configured.
	PricingEngineMode string
	// ProviderCommercialFieldsEnabled is a safety assertion: it must be false
	// and startup refuses true (Section 67.6).
	ProviderCommercialFieldsEnabled bool

	// Section 63 catalogue on error.code (ADR-004).
	Section63ErrorCodes bool

	// LogRedactionEnabled must be true in production (Section 67.9).
	LogRedactionEnabled bool

	// Rollout gates (Section 68). The *Disabled spelling keeps a zero-value
	// Config (as built in tests) on the historical behaviour, while Load
	// applies the Section 67.9 defaults.
	MarketplaceWritesDisabled        bool // FEATURE_CORPORATE_MARKETPLACE=false
	SponsoredProvisioningDisabled    bool // FEATURE_PROVIDER_SPONSORED_ACCOUNTS=false
	WarehouseDisabled                bool // FEATURE_WAREHOUSE=false
	OrganizationOnboardingDisabled   bool // FLEET_ORGANIZATION_ONBOARDING_ENABLED=false
	MarketplaceOrganizationAllowlist []string
	OnboardingOrganizationAllowlist  []string

	// Assignment policy values (Section 67.6).
	ProviderDeclineNoteMaxLength int
	AssignmentResponseTTL        time.Duration
}

func loadSection67() Section67 {
	return Section67{
		ServiceNameOverride: getEnv("SERVICE_NAME", ServiceName),
		PublicBasePath:      getEnv("PUBLIC_BASE_PATH", PublicBasePath),
		InternalBasePath:    getEnv("INTERNAL_BASE_PATH", InternalBasePath),

		DBStatementTimeout: getEnvDuration("DB_STATEMENT_TIMEOUT", 10*time.Second),
		DBMigrationLockID:  int64(getEnvInt("DB_MIGRATION_LOCK_ID", DefaultMigrationLockID)),

		PricingEngineMode:               getEnv("PRICING_ENGINE_MODE", PricingModeDisabled),
		ProviderCommercialFieldsEnabled: getEnvBool("PROVIDER_COMMERCIAL_FIELDS_ENABLED", false),
		Section63ErrorCodes:             getEnvBool("FLEET_PARTNER_SECTION63_ERROR_CODES", true),
		LogRedactionEnabled:             getEnvBool("LOG_REDACTION_ENABLED", true),

		MarketplaceWritesDisabled:        !getEnvBool("FEATURE_CORPORATE_MARKETPLACE", false),
		SponsoredProvisioningDisabled:    !getEnvBool("FEATURE_PROVIDER_SPONSORED_ACCOUNTS", false),
		OrganizationOnboardingDisabled:   !getEnvBool("FLEET_ORGANIZATION_ONBOARDING_ENABLED", true),
		MarketplaceOrganizationAllowlist: getEnvList("FLEET_MARKETPLACE_ORGANIZATION_ALLOWLIST"),
		OnboardingOrganizationAllowlist:  getEnvList("FLEET_ONBOARDING_ORGANIZATION_ALLOWLIST"),

		ProviderDeclineNoteMaxLength: getEnvInt("PROVIDER_DECLINE_NOTE_MAX_LENGTH", 500),
		AssignmentResponseTTL:        getEnvDuration("ASSIGNMENT_RESPONSE_TTL", 120*time.Second),
	}
}

// Fixed values the Section 67 settings are checked against.
const (
	PublicBasePath         = "/fleet-partner/v1"
	InternalBasePath       = "/internal/fleet-partner/v1"
	DefaultMigrationLockID = 7_304_113 // stable, Fleet-specific
	PricingModeDisabled    = "disabled"
	PricingModeExternal    = "external_policy_reference"
)

func (s Section67) validate(appEnv string) []string {
	var problems []string
	if s.ServiceNameOverride != ServiceName {
		problems = append(problems, "SERVICE_NAME must be "+ServiceName+" (the service identity is fixed)")
	}
	if s.PublicBasePath != PublicBasePath {
		problems = append(problems, "PUBLIC_BASE_PATH must be "+PublicBasePath+" (ADR-003)")
	}
	if s.InternalBasePath != InternalBasePath {
		problems = append(problems, "INTERNAL_BASE_PATH must be "+InternalBasePath+" (ADR-003)")
	}
	if s.ProviderCommercialFieldsEnabled {
		problems = append(problems, "PROVIDER_COMMERCIAL_FIELDS_ENABLED must be false: providers never receive customer price, commission, settlement or margin")
	}
	switch s.PricingEngineMode {
	case PricingModeDisabled, PricingModeExternal:
	default:
		problems = append(problems, "PRICING_ENGINE_MODE must be external_policy_reference or disabled")
	}
	if s.DBStatementTimeout < 0 {
		problems = append(problems, "DB_STATEMENT_TIMEOUT must not be negative")
	}
	if s.ProviderDeclineNoteMaxLength <= 0 {
		problems = append(problems, "PROVIDER_DECLINE_NOTE_MAX_LENGTH must be positive")
	}
	if s.ProviderDeclineNoteMaxLength > 4000 {
		problems = append(problems, "PROVIDER_DECLINE_NOTE_MAX_LENGTH must not exceed 4000")
	}
	if s.AssignmentResponseTTL < 15*time.Second || s.AssignmentResponseTTL > 30*time.Minute {
		problems = append(problems, "ASSIGNMENT_RESPONSE_TTL must be between 15s and 30m")
	}
	if appEnv == "production" && !s.LogRedactionEnabled {
		problems = append(problems, "LOG_REDACTION_ENABLED must be true in production")
	}
	return problems
}

// MarketplaceWritesAllowedFor reports whether organization-side marketplace
// writes (accept, assign, provider-direct accept) are enabled for orgID:
// the feature must be on and, when an allowlist is configured, the
// organization must be on it (Section 68 R5 controlled acceptance).
func (s Section67) MarketplaceWritesAllowedFor(orgID string) bool {
	if s.MarketplaceWritesDisabled {
		return false
	}
	return allowlisted(s.MarketplaceOrganizationAllowlist, orgID)
}

// OnboardingAllowedFor applies the Section 68 R2 pilot gate to an existing
// organization. An empty allowlist admits every organization.
func (s Section67) OnboardingAllowedFor(orgID string) bool {
	if s.OrganizationOnboardingDisabled {
		return false
	}
	return allowlisted(s.OnboardingOrganizationAllowlist, orgID)
}

func allowlisted(list []string, orgID string) bool {
	if len(list) == 0 {
		return true
	}
	for _, id := range list {
		if id == orgID {
			return true
		}
	}
	return false
}
