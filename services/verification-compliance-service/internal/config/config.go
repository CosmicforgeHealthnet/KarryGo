package config

import (
	"errors"
	"net/url"
	"os"
	"strings"
)

type Config struct {
	AppEnv            string
	HTTPAddr          string
	DatabaseURL       string
	Migration         bool
	PrivateAPIEnabled bool
	ServiceSecrets    string
	AllowedCallers    string

	// OrganizationDecisionCallers may record a company verification decision
	// (VERIFICATION_COMPLIANCE_ORGANIZATION_DECISION_CALLERS). Separate from
	// AllowedCallers so the submitting service cannot decide its own
	// submission.
	OrganizationDecisionCallers string

	VendorCallbackURL    string
	VendorCallbackSecret string
	// FleetEventsURL is fleet-partner-service's base origin; organization
	// verification decisions are delivered there, signed with
	// FleetEventsSecret (the secret Fleet trusts for this service).
	FleetEventsURL    string
	FleetEventsSecret string

	// AssetCapabilityCertificationEnabled is Section 12's kill switch
	// (ASSET_CAPABILITY_CERTIFICATION_ENABLED). It gates WRITES only: opening a
	// case, recording a decision, registering a document. Reads stay open while
	// it is false, because an operational service asking "is this asset
	// certified?" during a rollout pause must keep getting the true stored
	// answer -- a disabled flag that hid existing certifications would make
	// certification-gated work look ungated, which is the one failure mode a
	// safety flag must never have.
	AssetCapabilityCertificationEnabled bool

	// Per-authority certification callback endpoints. Each is a bare origin;
	// the path is fixed per authority because the three services mount their
	// internal groups differently and deriving one path from a base URL would
	// have to guess which.
	TaxiCallbackURL        string
	TaxiCallbackSecret     string
	DispatchCallbackURL    string
	DispatchCallbackSecret string
	HaulingCallbackURL     string
	HaulingCallbackSecret  string

	// Media is where evidence bytes live. Without it, cited evidence cannot be
	// bound to the asset it claims to describe, so citations are refused rather
	// than trusted.
	MediaBaseURL string
	MediaToken   string
	// MediaPrivateSecret signs reads of private media objects (vendor documents).
	MediaPrivateSecret string

	// Section 18. AutomationEnabled (VERIFICATION_COMPLIANCE_AUTOMATION_ENABLED)
	// runs the leased pre-verification worker that records findings and an
	// advisory recommendation; it never changes a formal status.
	// CaseExpiryEnabled (VERIFICATION_COMPLIANCE_CASE_EXPIRY_ENABLED) moves
	// VERIFIED vendor cases past their expiry to EXPIRED. Both default false.
	AutomationEnabled bool
	CaseExpiryEnabled bool
	// ExternalAuthority names an external verification provider. No registry
	// or KYC provider is contracted, so the only accepted values are "" and
	// "disabled"; anything else is refused rather than silently ignored.
	ExternalAuthority string

	// X4 (Fleet gap 60-2): FleetPlatformEventsEnabled records provider
	// standing and vehicle document decisions as provider.verification.changed
	// / vehicle.verification.changed and relays them to Fleet's
	// platform-events ingest at FleetEventsURL, signed with FleetEventsSecret.
	// Default false.
	FleetPlatformEventsEnabled bool

	// C6: provider and vehicle intake. ProviderIntakeEnabled
	// (VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_ENABLED) opens the signed intake
	// used by dispatch, taxi and hauling; ProviderIntakeCallers
	// (VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_CALLERS) is its allowlist. A
	// caller may only ever submit its own subject types. Decisions return over
	// the per-authority callback pairs above.
	ProviderIntakeEnabled bool
	ProviderIntakeCallers string
}

func Load() Config {
	return Config{
		AppEnv:            getEnv("APP_ENV", "development"),
		HTTPAddr:          getEnv("HTTP_ADDR", ":8108"),
		DatabaseURL:       getEnv("VERIFICATION_COMPLIANCE_DATABASE_URL", "postgres://cosmicforge_logistics:cosmicforge_logistics@localhost:5440/verification_compliance_service?sslmode=disable"),
		Migration:         getEnv("VERIFICATION_COMPLIANCE_MIGRATION", "false") == "true",
		PrivateAPIEnabled: getEnv("VERIFICATION_COMPLIANCE_PRIVATE_API_ENABLED", "false") == "true",
		ServiceSecrets:    os.Getenv("VERIFICATION_COMPLIANCE_SERVICE_SECRETS"),
		AllowedCallers:    getEnv("VERIFICATION_COMPLIANCE_ALLOWED_CALLERS", "fleet-partner-service,vendor-service,admin-backoffice-service"),

		OrganizationDecisionCallers: getEnv("VERIFICATION_COMPLIANCE_ORGANIZATION_DECISION_CALLERS", "admin-backoffice-service"),
		VendorCallbackURL:           strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_URL")),
		VendorCallbackSecret:        strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_SECRET")),
		FleetEventsURL:              strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_FLEET_EVENTS_URL")),
		FleetEventsSecret:           strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_FLEET_EVENTS_SECRET")),

		AssetCapabilityCertificationEnabled: getEnv("ASSET_CAPABILITY_CERTIFICATION_ENABLED", "false") == "true",

		TaxiCallbackURL:        strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_TAXI_CALLBACK_URL")),
		TaxiCallbackSecret:     strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_TAXI_CALLBACK_SECRET")),
		DispatchCallbackURL:    strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_URL")),
		DispatchCallbackSecret: strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_SECRET")),
		HaulingCallbackURL:     strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_HAULING_CALLBACK_URL")),
		HaulingCallbackSecret:  strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_HAULING_CALLBACK_SECRET")),

		MediaBaseURL:       strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_MEDIA_BASE_URL")),
		MediaToken:         strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_MEDIA_TOKEN")),
		MediaPrivateSecret: strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_MEDIA_PRIVATE_SECRET")),

		AutomationEnabled: getEnv("VERIFICATION_COMPLIANCE_AUTOMATION_ENABLED", "false") == "true",
		CaseExpiryEnabled: getEnv("VERIFICATION_COMPLIANCE_CASE_EXPIRY_ENABLED", "false") == "true",
		ExternalAuthority: strings.TrimSpace(os.Getenv("VERIFICATION_COMPLIANCE_EXTERNAL_AUTHORITY")),

		// X4 (Fleet gap 60-2).
		FleetPlatformEventsEnabled: getEnv("VERIFICATION_COMPLIANCE_FLEET_PLATFORM_EVENTS_ENABLED", "false") == "true",

		ProviderIntakeEnabled: getEnv("VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_ENABLED", "false") == "true",
		ProviderIntakeCallers: getEnv("VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_CALLERS", "driver-dispatch-delivery-service,driver-taxi-service,driver-hauling-service"),
	}
}

func (c Config) Validate() error {
	var p []string
	if c.DatabaseURL == "" {
		p = append(p, "VERIFICATION_COMPLIANCE_DATABASE_URL is required")
	}
	if c.PrivateAPIEnabled {
		if strings.TrimSpace(c.ServiceSecrets) == "" {
			p = append(p, "VERIFICATION_COMPLIANCE_SERVICE_SECRETS is required")
		}
		if strings.TrimSpace(c.AllowedCallers) == "" {
			p = append(p, "VERIFICATION_COMPLIANCE_ALLOWED_CALLERS is required")
		}
		for _, name := range strings.Split(c.OrganizationDecisionCallers, ",") {
			if strings.TrimSpace(name) == "fleet-partner-service" {
				p = append(p, "VERIFICATION_COMPLIANCE_ORGANIZATION_DECISION_CALLERS must not include fleet-partner-service: the submitting service cannot decide its own submission")
			}
		}
	}
	if c.FleetPlatformEventsEnabled && (c.FleetEventsURL == "" || c.FleetEventsSecret == "") {
		p = append(p, "VERIFICATION_COMPLIANCE_FLEET_PLATFORM_EVENTS_ENABLED requires VERIFICATION_COMPLIANCE_FLEET_EVENTS_URL and VERIFICATION_COMPLIANCE_FLEET_EVENTS_SECRET")
	}
	if (c.VendorCallbackURL == "") != (c.VendorCallbackSecret == "") {
		p = append(p, "VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_URL and VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_SECRET must be configured together")
	}
	if c.VendorCallbackURL != "" {
		parsed, err := url.ParseRequestURI(c.VendorCallbackURL)
		if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
			p = append(p, "VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_URL must be an absolute http(s) URL")
		}
	}
	p = append(p, c.validateAssetCapability()...)
	if c.ProviderIntakeEnabled {
		if !c.PrivateAPIEnabled {
			p = append(p, "VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_ENABLED requires VERIFICATION_COMPLIANCE_PRIVATE_API_ENABLED")
		}
		if strings.TrimSpace(c.ProviderIntakeCallers) == "" {
			p = append(p, "VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_CALLERS is required when the provider intake is enabled")
		}
	}
	if c.ExternalAuthority != "" && c.ExternalAuthority != "disabled" {
		p = append(p, "VERIFICATION_COMPLIANCE_EXTERNAL_AUTHORITY: no external verification provider is contracted; only \"disabled\" is accepted")
	}
	if c.AutomationEnabled && (c.MediaBaseURL == "") != (c.MediaToken == "") {
		p = append(p, "VERIFICATION_COMPLIANCE_AUTOMATION_ENABLED with Media requires both VERIFICATION_COMPLIANCE_MEDIA_BASE_URL and VERIFICATION_COMPLIANCE_MEDIA_TOKEN")
	}
	if len(p) > 0 {
		return errors.New("configuration invalid: " + strings.Join(p, "; "))
	}
	return nil
}

// assetAuthorityCallback is one authority's certification callback pair.
type assetAuthorityCallback struct {
	name      string
	urlEnv    string
	secretEnv string
	url       string
	secret    string
}

// AssetAuthorityCallbacks returns the configured per-authority callbacks.
func (c Config) AssetAuthorityCallbacks() []assetAuthorityCallback {
	return []assetAuthorityCallback{
		{"TAXI", "VERIFICATION_COMPLIANCE_TAXI_CALLBACK_URL", "VERIFICATION_COMPLIANCE_TAXI_CALLBACK_SECRET", c.TaxiCallbackURL, c.TaxiCallbackSecret},
		{"DISPATCH", "VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_URL", "VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_SECRET", c.DispatchCallbackURL, c.DispatchCallbackSecret},
		{"HAULING", "VERIFICATION_COMPLIANCE_HAULING_CALLBACK_URL", "VERIFICATION_COMPLIANCE_HAULING_CALLBACK_SECRET", c.HaulingCallbackURL, c.HaulingCallbackSecret},
	}
}

// validateAssetCapability rejects configurations that cannot work.
//
// Each rule exists because the alternative failure is silent. A certification
// feature with no reachable authority records decisions nobody ever receives,
// so the asset is suspended here and eligible where work is dispatched. A
// feature with no Media integration can never register a document, so the whole
// evidence path is dead while looking enabled. Neither shows up as an error at
// runtime; both show up as an asset doing work it should not.
func (c Config) validateAssetCapability() []string {
	var p []string
	for _, callback := range c.AssetAuthorityCallbacks() {
		if (callback.url == "") != (callback.secret == "") {
			p = append(p, callback.urlEnv+" and "+callback.secretEnv+" must be configured together")
			continue
		}
		if callback.url == "" {
			continue
		}
		parsed, err := url.ParseRequestURI(callback.url)
		if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
			p = append(p, callback.urlEnv+" must be an absolute http(s) origin")
		}
	}
	if !c.AssetCapabilityCertificationEnabled {
		return p
	}
	if (c.MediaBaseURL == "") != (c.MediaToken == "") {
		p = append(p, "VERIFICATION_COMPLIANCE_MEDIA_BASE_URL and VERIFICATION_COMPLIANCE_MEDIA_TOKEN must be configured together")
	}
	if c.MediaBaseURL == "" {
		p = append(p, "ASSET_CAPABILITY_CERTIFICATION_ENABLED requires VERIFICATION_COMPLIANCE_MEDIA_BASE_URL: evidence cannot be bound to an asset without Media")
	}
	reachable := 0
	for _, callback := range c.AssetAuthorityCallbacks() {
		if callback.url != "" && callback.secret != "" {
			reachable++
		}
	}
	if reachable == 0 {
		p = append(p, "ASSET_CAPABILITY_CERTIFICATION_ENABLED requires at least one authority callback: decisions would be recorded and never delivered")
	}
	return p
}

func getEnv(key string, fallback string) string {
	value := os.Getenv(key)
	if value == "" {
		return fallback
	}

	return value
}
