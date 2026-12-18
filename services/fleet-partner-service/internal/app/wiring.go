package app

import (
	"context"
	fleetchathttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetchat/http"
	specializedrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/specialized/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/securityevents"
	"cosmicforge/logistics/shared/go/commcontract"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/redis/go-redis/v9"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	analyticshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/analytics/http"
	analyticsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/analytics/usecases"
	approvalhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/http"
	approvalrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/repositories"
	approvalusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/usecases"
	assetshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/http"
	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	assetsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/usecases"
	audithttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/audit/http"
	auditrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/audit/repositories"
	authclients "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/clients"
	authhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/http"
	authrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/repositories"
	authusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/usecases"
	backgroundopshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/backgroundops/http"
	bulkhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/http"
	bulkusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/usecases"
	communicationshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/communications/http"
	communicationsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/communications/usecases"
	wallethttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/http"
	walletusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/usecases"
	compliancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/http"
	compliancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	compliancerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/repositories"
	complianceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/usecases"
	crmhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/http"
	crmusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/usecases"
	dashboardhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/dashboard/http"
	dashboardusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/dashboard/usecases"
	documenthttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/documents/http"
	documentrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/documents/repositories"
	documentusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/documents/usecases"
	eligibilityhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/eligibility/http"
	eligibilityrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/eligibility/repositories"
	eligibilityusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/eligibility/usecases"
	engagementhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/http"
	engagementusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/engagement/usecases"
	exportshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/http"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	financehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/http"
	financerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/repositories"
	financeusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/usecases"
	financeopshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/http"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	fleetpartnerhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetpartner/http"
	fleetpartnermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetpartner/models"
	fleetpartnerrepositories "cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetpartner/repositories"
	fleetpartnerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/fleetpartner/usecases"
	fuelhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/http"
	fuelusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/usecases"
	governancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/http"
	governanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/usecases"
	inspectionshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/http"
	inspectionsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/usecases"
	integrationshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/http"
	integrationsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/models"
	integrationsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/repositories"
	integrationsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/usecases"
	legalholdhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/legalhold/http"
	legalholdusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/legalhold/usecases"
	maintenancehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/http"
	maintenanceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/usecases"
	managedmembershttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/managedmembers/http"
	managedmembersrepositories "cosmicforge/logistics/services/fleet-partner-service/internal/features/managedmembers/repositories"
	managedmembersusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/managedmembers/usecases"
	manifestshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/manifests/http"
	manifestsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/manifests/usecases"
	marketplacehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/http"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	ordershttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/http"
	ordersrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/repositories"
	ordersusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/usecases"
	orghttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/http"
	orgrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/repositories"
	orgusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/usecases"
	packageshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/http"
	packagesusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/usecases"
	privatehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/http"
	privaterepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/repositories"
	privateusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/usecases"
	proofhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/http"
	proofmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/models"
	proofrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/repositories"
	proofusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/usecases"
	providershttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/http"
	providerrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/repositories"
	providerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/realtime"
	recurringhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/recurringorders/http"
	recurringusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/recurringorders/usecases"
	retentionexecutionhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/retentionexecution/http"
	retentionpolicyhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/retentionpolicy/http"
	retentionpolicyusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/retentionpolicy/usecases"
	safetyfeature "cosmicforge/logistics/services/fleet-partner-service/internal/features/safety"
	safetyhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/safety/http"
	safetyrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/safety/repositories"
	safetyusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/safety/usecases"
	searchhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/search/http"
	searchusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/search/usecases"
	securitysettingshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/securitysettings/http"
	securitysettingsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/securitysettings/usecases"
	cataloghttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/servicecatalog/http"
	catalogusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/servicecatalog/usecases"
	shipmentshttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/http"
	shipmentsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/repositories"
	shipmentsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/usecases"
	specializedhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/specialized/http"
	specializedmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/specialized/models"
	specializedusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/specialized/usecases"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
	staffusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	trackinghttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/http"
	warehousehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/http"
	warehousemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/models"
	warehouserepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/repositories"
	warehouseusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/usecases"
	workforcehttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/http"
	workforcerepositories "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/repositories"
	workforceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/cache"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/circuitbreaker"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ratelimit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/retentionexec"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
	"cosmicforge/logistics/services/fleet-partner-service/internal/scheduler"
)

// Components bundles the wired application services so both the API binary
// and the worker binary build the same object graph.
type Components struct {
	Pool *pgxpool.Pool
	// Metrics backs observability for anything Registrars wires up directly
	// (currently: rate-limit denial counters). Everything else in this
	// struct already threads its own *observability.Metrics through its own
	// Build* constructor; this field exists only because Registrars itself
	// has no metrics parameter.
	Metrics       *observability.Metrics
	Auth          *authusecases.Service
	Staff         *staffusecases.Service
	Organizations *orgusecases.Service
	Providers     *providerusecases.Service
	Resolver      *staffusecases.MembershipResolver
	Authorizer    *accesscontrol.Authorizer
	Sessions      *authrepos.SessionRepository
	Challenges    *authrepos.ChallengeRepository
	Invitations   *staffrepos.InvitationRepository
	ProviderRepo  *providerrepos.Repository
	Contracts     platformclients.ContractSet
	// Safety records fleet-side incident and dispute references. Always
	// constructed; whether it can VERIFY a reference depends on the
	// support-dispute client being configured, and an unconfigured client
	// makes the write fail closed rather than the feature disappear.
	Safety  *safetyusecases.Service
	Finance *financeusecases.Service
	// Documents is always constructed. Whether a document can be UPLOADED or
	// DOWNLOADED depends on the media client being configured and the flags
	// being on; an unconfigured client makes those paths fail closed, and it
	// never makes the read surface or the eligibility rule disappear.
	Documents *documentusecases.Service
	// Eligibility and Approvals are always constructed. Whether a vehicle or
	// provider question can be ANSWERED depends on the authority client being
	// configured, and an unconfigured client makes the decision UNKNOWN — it
	// never makes the gate disappear.
	Eligibility *eligibilityusecases.Service
	Approvals   *approvalusecases.Service
	// CRM is the Section 14 customer relationship, quotation, contract, SLA
	// and credit-policy service. Always constructed; its writes fail closed
	// when the flags are off, when the kill switch is engaged, or when Media
	// is unconfigured — it never makes the read surface disappear.
	CRM *crmusecases.Service
	// ServiceCatalog and Orders are the Section 15 (WP14) private-order core.
	// Orders reads through the CRM and ServiceCatalog repositories directly —
	// sibling feature packages of the same organization database — for
	// customer/credit/contract validation, catalogue activity and Section 14's
	// quotation-conversion-intent handoff. Always constructed; both fail
	// closed to not-found when their enablement flag is off.
	ServiceCatalog *catalogusecases.Service
	Orders         *ordersusecases.Service
	// Shipments is Section 15 slice A4. Always constructed; fails closed to
	// not-found when its enablement flag is off.
	Shipments         *shipmentsusecases.Service
	Packages          *packagesusecases.Service
	Manifests         *manifestsusecases.Service
	RecurringOrders   *recurringusecases.Service
	BulkImports       *bulkusecases.Service
	PrivateOperations *privateusecases.Service
	DispatchControl   *Section16
	Workforce         *workforceusecases.Service
	Assets            *assetsusecases.Service
	Inspections       *inspectionsusecases.Service
	Maintenance       *maintenanceusecases.Service
	Fuel              *fuelusecases.Service
	Compliance        *complianceusecases.Service
	SafetyOperations  *safetyfeature.OperationsService
	Proof             *proofusecases.Service
	Specialized       *specializedusecases.Service
	Warehouse         *warehouseusecases.Service
	FinanceOperations *financeopsusecases.Service
	Engagement        *engagementusecases.Service
	Analytics         *analyticsusecases.Service
	Governance        *governanceusecases.Service
	Communications    *communicationsusecases.Service
	Marketplace       *mktusecases.Service
	FleetPartner      *fleetpartnerusecases.Service
	// Search is the Section 25 (partial slice) full-text search projection.
	// Always constructed; with the enablement flag off its route answers
	// not-found. It is a read-side projection only — nothing else in this
	// service is called from inside Search's transaction, and Search is
	// called from inside no other feature's transaction either.
	Search *searchusecases.Service
	// Exports is the Section 25D generic asynchronous export framework.
	// Always constructed; with the enablement flag off its routes answer
	// not-found. Only the ORDERS dataset adapter is registered so far — see
	// BuildExportsService.
	Exports         *exportsusecases.Service
	Synchronization *synchronization.Service
	// Idempotency backs HTTP-level command replay (Idempotency-Key) for
	// Section 15 creation routes that require it, starting with shipments.
	Idempotency *idempotency.Store
	// Limiter bounds the unauthenticated customer quotation routes. Without
	// it those routes are not mounted at all: an unlimited token-validation
	// endpoint is a brute-force oracle.
	Limiter ratelimit.Limiter
	// RetentionRunner is Section 28's executable-retention engine. Always
	// constructed (same posture as every other Components field); whether
	// its durable job handler is actually registered on the worker depends
	// on cfg.RetentionExecutionEnabled, wired in cmd/main.go -- an
	// unregistered handler means EXECUTE-mode runs stay PENDING forever
	// (never silently run), and DRY_RUN previews (synchronous, no job
	// queue involved) are unaffected either way.
	RetentionRunner *retentionexec.Runner
	// RetentionExpiredExportReady, RetentionSupportMetadataReady and
	// RetentionSupersededProjectionReady report whether each of the three
	// extra retention class executors (see Registrars, where they are
	// set) found its real mandatory dependency configured and was
	// therefore actually registered on RetentionRunner -- OrgContact,
	// this package's original executor, has no external dependency and is
	// always registered, so it has no corresponding field. cmd/main.go
	// reads these to build a readiness check that fails closed when
	// cfg.RetentionExecutionEnabled is true but one of these is false,
	// rather than silently running with fewer classes than a deployment
	// believes it enabled.
	RetentionExpiredExportReady        bool
	RetentionSupportMetadataReady      bool
	RetentionSupersededProjectionReady bool
	// CompanyWallet is the Section 13 company wallet and provider sub-wallet
	// service. Always constructed; its writes fail closed when the Wallet
	// client is unconfigured or its flags are off.
	CompanyWallet *walletusecases.Service
	Integrations  *integrationsusecases.Service
	// SecurityEvents is the W5 general security-event store and session
	// risk engine.
	SecurityEvents *securityevents.Recorder
}

// BuildComponents assembles the domain services.
//
// The OTP sender is always the notification-service adapter: no logging or
// no-op sender is selectable from configuration, so OTP delivery can never
// falsely succeed in production. Tests inject a fake sender directly.
func BuildComponents(cfg config.Config, pool *pgxpool.Pool, redisClient *redis.Client, metrics *observability.Metrics) *Components {
	// W7 (Section 60.9): every client built below gets per-service
	// read/write timeouts unless its options set them explicitly.
	platformclients.ConfigureDownstreamTimeouts(cfg)
	outbox := events.NewOutboxRepository(pool)
	publisher := events.NewDomainPublisher(outbox)
	securityRecorder := securityevents.NewRecorder(pool, publisher)

	notificationCfg := cfg.Clients["notification-service"]
	if cfg.IntegrationsKillSwitch {
		notificationCfg.BaseURL = ""
		notificationCfg.Secret = nil
	}
	sender := authclients.NewNotificationSender(notificationCfg.BaseURL, notificationCfg.Secret, cfg.HTTPClientTimeout)

	var entryCache *cache.Cache
	var limiter ratelimit.Limiter = ratelimit.NewMemoryLimiter()
	if redisClient != nil {
		entryCache = cache.New(redisClient)
		limiter = ratelimit.NewRedisLimiter(redisCounter{client: redisClient})
	}

	// Contracts for capabilities the authoritative services do not expose
	// yet: fail-closed adapters plus reconciliation (see the audit doc).
	contracts := platformclients.NewUnconfiguredContracts()
	walletCfg := cfg.Clients["payment-wallet-service"]
	if !cfg.IntegrationsKillSwitch && walletCfg.BaseURL != "" && len(walletCfg.Secret) > 0 {
		contracts.Wallet = platformclients.NewWalletClient(platformclients.Options{ServiceName: "payment-wallet-service", BaseURL: walletCfg.BaseURL, Secret: walletCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	}
	mediaCfg := cfg.Clients["media-file-service"]
	if !cfg.IntegrationsKillSwitch && mediaCfg.Configured() {
		contracts.Media = platformclients.NewMediaFileClient(platformclients.Options{ServiceName: "media-file-service", BaseURL: mediaCfg.BaseURL, Secret: mediaCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	}
	verificationCfg := cfg.Clients["verification-compliance-service"]
	if !cfg.IntegrationsKillSwitch && verificationCfg.Configured() {
		contracts.Verification = platformclients.NewVerificationClient(platformclients.Options{ServiceName: "verification-compliance-service", BaseURL: verificationCfg.BaseURL, Secret: verificationCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	}
	haulingCfg := cfg.Clients["driver-hauling-service"]
	if haulingCfg.Configured() && cfg.ExecutionCapabilities().Hauling {
		haulingClient := platformclients.NewHaulingProviderClient(platformclients.Options{
			ServiceName: "driver-hauling-service", BaseURL: haulingCfg.BaseURL, Secret: haulingCfg.Secret,
			Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv,
			MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
			Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
		})
		contracts.Providers[platformclients.CategoryHauling] = haulingClient
		contracts.HaulingLinks = haulingClient
	}
	// FLEET-10.2: managed providers for Dispatch and Taxi, behind their own
	// flags. Without them both categories keep the fail-closed adapter.
	providerClientOptions := func(service string, client config.ClientConfig) platformclients.Options {
		return platformclients.Options{
			ServiceName: service, BaseURL: client.BaseURL, Secret: client.Secret,
			Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv,
			MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
			Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
		}
	}
	if dispatchCfg, ok := cfg.DispatchProviderClient(); ok && cfg.DispatchManagedProvidersEnabled && !cfg.IntegrationsKillSwitch {
		contracts.Providers[platformclients.CategoryDispatch] = platformclients.NewDispatchProviderClient(
			providerClientOptions("driver-dispatch-delivery-service", dispatchCfg))
	}
	if taxiCfg := cfg.Clients["driver-taxi-service"]; taxiCfg.Configured() && cfg.TaxiManagedProvidersEnabled && !cfg.IntegrationsKillSwitch {
		contracts.Providers[platformclients.CategoryTaxi] = platformclients.NewTaxiProviderClient(
			providerClientOptions("driver-taxi-service", taxiCfg))
	}

	members := staffrepos.NewMemberRepository(pool)
	roles := staffrepos.NewRoleRepository(pool)
	invitations := staffrepos.NewInvitationRepository(pool)
	sessions := authrepos.NewSessionRepository(pool)
	challenges := authrepos.NewChallengeRepository(pool)

	// The durable eligibility gate. Built from the shared helper so the API
	// binary and the marketplace worker cannot end up with different rules.
	eligibilityService := eligibilityusecases.Build(cfg, pool, metrics)

	organizations := orgusecases.NewService(orgusecases.Options{
		// Section 68 R2: draft creation needs onboarding open; submission
		// also needs the organization on the pilot allowlist when one is set.
		OnboardingAllowed: func(organizationID string) bool {
			if organizationID == "" {
				return !cfg.Section67.OrganizationOnboardingDisabled
			}
			return cfg.Section67.OnboardingAllowedFor(organizationID)
		},
		Pool:          pool,
		Organizations: orgrepos.NewOrganizationRepository(pool),
		Onboarding:    orgrepos.NewOnboardingRepository(pool),
		Branches:      orgrepos.NewBranchRepository(pool),
		Departments:   orgrepos.NewDepartmentRepository(pool),
		Settings:      orgrepos.NewSettingsRepository(pool),
		Contracts:     contracts,
		Eligibility:   eligibilityService,
		Events:        publisher,
		Metrics:       metrics,
		// ADR-006: staging may waive the wallet gate; validation refuses it
		// in production.
		WalletGateWaived: cfg.ActivationWalletGateWaived,
	})

	staffService := staffusecases.NewService(staffusecases.Options{
		Pool:               pool,
		Members:            members,
		Invitations:        invitations,
		Roles:              roles,
		Organizations:      organizations,
		Sender:             sender,
		Sessions:           sessions,
		Events:             publisher,
		Metrics:            metrics,
		InvitationSecret:   cfg.SessionSecret,
		InvitationTTL:      cfg.StaffInvitationTTL,
		AcceptURLTemplate:  cfg.StaffAcceptURL,
		DefaultCountryCode: cfg.DefaultCountryCode,
	})
	// The organization service needs the staff service to create the founding
	// owner membership; wiring it after construction avoids an import cycle.
	organizations.SetMembershipCreator(staffService)

	providerRepo := providerrepos.NewRepository(pool)
	providers := providerusecases.NewService(providerusecases.Options{
		Pool:               pool,
		Providers:          providerRepo,
		Organizations:      organizations,
		Contracts:          contracts,
		Eligibility:        eligibilityService,
		Sender:             sender,
		Events:             publisher,
		Metrics:            metrics,
		InvitationSecret:   cfg.SessionSecret,
		InvitationTTL:      cfg.ProviderInvitationTTL,
		AcceptURLTemplate:  cfg.ProviderAcceptURL,
		DefaultCountryCode: cfg.DefaultCountryCode,
		ProvisioningAllowed: func(string) bool {
			return !cfg.Section67.SponsoredProvisioningDisabled
		},
	})

	approvalService := approvalusecases.NewService(approvalusecases.Options{
		Pool:        pool,
		Approvals:   approvalrepos.NewRepository(pool),
		Eligibility: eligibilityService,
		Roles:       roles,
		Subjects:    approvalrepos.NewSubjectVersions(pool),
		Events:      publisher,
		Metrics:     metrics,
	})

	authService := authusecases.NewService(authusecases.Options{
		Pool:               pool,
		Identities:         authrepos.NewIdentityRepository(pool),
		Challenges:         challenges,
		Sessions:           sessions,
		SecurityEvents:     authrepos.NewSecurityEventRepository(pool),
		Sender:             sender,
		Limiter:            limiter,
		Metrics:            metrics,
		Memberships:        staffService,
		Invitations:        staffService,
		OTPSecret:          cfg.OTPSecret,
		SessionSecret:      cfg.SessionSecret,
		ContactSecret:      cfg.ContactSecret,
		AccessSigner:       AccessSigner(cfg),
		SecurityRecorder:   securityRecorder,
		OTPLength:          cfg.OTPLength,
		OTPExpiry:          cfg.OTPExpiry,
		OTPMaxAttempts:     cfg.OTPMaxAttempts,
		OTPResendCooldown:  cfg.OTPResendCooldown,
		OTPMaxPerHour:      cfg.OTPMaxPerHour,
		AccessTokenTTL:     cfg.AccessTokenTTL,
		RefreshTokenTTL:    cfg.RefreshTokenTTL,
		StepUpTTL:          cfg.StepUpTTL,
		DefaultCountryCode: cfg.DefaultCountryCode,
	})

	// Safety references. The validator is a real client whenever the
	// support-dispute base URL and secret are configured; otherwise it is nil,
	// and every attempt to record a verifiable reference is refused rather
	// than downgraded.
	supportCfg := cfg.Clients["support-dispute-service"]
	var safetyValidator platformclients.SafetyReferenceValidator
	if supportCfg.BaseURL != "" && len(supportCfg.Secret) > 0 {
		safetyValidator = platformclients.NewSupportDisputeReferenceClient(platformclients.Options{
			ServiceName: "support-dispute-service",
			BaseURL:     supportCfg.BaseURL,
			Secret:      supportCfg.Secret,
			Timeout:     cfg.HTTPClientTimeout,
			Metrics:     metrics,
			Environment: cfg.AppEnv,
			MaxRetries:  cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
			Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
		})
	}
	safetyService := safetyusecases.NewService(safetyusecases.Options{
		Pool:       pool,
		References: safetyrepos.NewReferenceRepository(pool),
		Validator:  safetyValidator,
		Events:     publisher,
		Metrics:    metrics,
	})

	var dispatchRestrictions, haulingRestrictions, taxiRestrictions platformclients.RestrictionAuthority
	if !cfg.IntegrationsKillSwitch {
		if dc := cfg.Clients["driver-dispatch-delivery-service"]; dc.Configured() {
			dispatchRestrictions = platformclients.NewRestrictionClient(platformclients.New(platformclients.Options{ServiceName: "driver-dispatch-delivery-service", BaseURL: dc.BaseURL, Secret: dc.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}}), "/api/v1/internal/restrictions")
		}
		if hc := cfg.Clients["driver-hauling-service"]; hc.Configured() {
			haulingRestrictions = platformclients.NewRestrictionClient(platformclients.New(platformclients.Options{ServiceName: "driver-hauling-service", BaseURL: hc.BaseURL, Secret: hc.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}}), "/api/v1/hauling/internal/restrictions")
		}
		// Taxi's restriction authority, on the same client config Fleet uses
		// for Taxi execution. Unset, Taxi is simply not a propagation target
		// (compliance.Options.Taxi).
		if tc := cfg.Clients["driver-taxi-service"]; tc.Configured() {
			taxiRestrictions = platformclients.NewRestrictionClient(platformclients.New(platformclients.Options{ServiceName: "driver-taxi-service", BaseURL: tc.BaseURL, Secret: tc.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}}), TaxiRestrictionsPath)
		}
	}
	complianceService := complianceusecases.NewService(complianceusecases.Options{Pool: pool, Repository: compliancerepos.NewRepository(pool), Events: publisher, Dispatch: dispatchRestrictions, Hauling: haulingRestrictions, Taxi: taxiRestrictions, Flags: compliancemodels.Flags{Compliance: cfg.ComplianceEnabled, Restrictions: cfg.RestrictionPropagationEnabled, Workers: cfg.Section19WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	financeService := BuildFinanceService(cfg, pool, metrics).WithEligibility(eligibilityService)
	restrictionGate := complianceRestrictionGate{service: complianceService}
	workforceService := workforceusecases.NewService(workforceusecases.Options{Repository: workforcerepositories.NewRepository(), Pool: pool, Events: publisher, Media: contracts.Media, Restrictions: restrictionGate, Flags: workforceusecases.Flags{Workforce: cfg.WorkforceEnabled, Shifts: cfg.ShiftsEnabled, Leave: cfg.LeaveEnabled, Qualifications: cfg.QualificationsEnabled, Training: cfg.TrainingEnabled, Performance: cfg.PerformanceSnapshotsEnabled, Workers: cfg.Section17WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	section18 := BuildSection18Services(Section18Options{Pool: pool, Events: publisher, Media: contracts.Media, Restrictions: restrictionGate, Approvals: NewApprovalGate(approvalService), WorkOrderApprovalThresholdMinor: cfg.WorkOrderApprovalThresholdMinor, Flags: assetsmodels.Flags{Assets: cfg.AssetsEnabled, Assignments: cfg.AssetAssignmentsEnabled, Inspections: cfg.InspectionsEnabled, Maintenance: cfg.MaintenanceEnabled, Breakdowns: cfg.BreakdownsEnabled, Inventory: cfg.PartsInventoryEnabled, Fuel: cfg.FuelRecordsEnabled, Workers: cfg.Section18WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	assetsService := section18.Assets
	privateOperations := BuildPrivateOperationsService(cfg, pool, publisher, metrics, workforceService, assetsService, restrictionGate)
	dispatchControl := BuildSection16Service(cfg, pool, publisher, privateOperations, eligibilityService, workforceService, assetsService, restrictionGate)
	section18.SetAlertSink(dispatchControl.Dispatch)

	safetyOperations := safetyfeature.NewOperationsService(safetyfeature.OperationsOptions{Pool: pool, Events: publisher, Media: contracts.Media, Flags: safetyfeature.OperationsFlags{Reports: cfg.SafetyReportsEnabled, Incidents: cfg.IncidentsEnabled, Workers: cfg.Section19WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	proofService := proofusecases.NewService(proofusecases.Options{Pool: pool, Repository: proofrepos.NewRepository(pool), Events: publisher, Media: contracts.Media, HashSecret: cfg.ProofHMACSecret, Flags: proofmodels.Flags{Policies: cfg.ProofPoliciesEnabled, Records: cfg.ProofRecordsEnabled, Workers: cfg.Section19WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	specializedService := specializedusecases.NewService(specializedusecases.Options{Pool: pool, Repository: specializedrepos.NewRepository(pool), Events: publisher, Media: contracts.Media, Flags: specializedmodels.Flags{Enabled: cfg.SpecializedLogisticsEnabled, Workers: cfg.Section20WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch, Modules: map[string]bool{specializedmodels.Courier: cfg.CourierLastMileEnabled, specializedmodels.Taxi: cfg.TaxiPassengerEnabled, specializedmodels.Hauling: cfg.TruckingHaulageEnabled, specializedmodels.Heavy: cfg.HeavySpecializedEnabled, specializedmodels.Freight: cfg.FreightForwardingEnabled, specializedmodels.ColdChain: cfg.ColdChainEnabled, specializedmodels.Medical: cfg.MedicalSensitiveEnabled, specializedmodels.Agricultural: cfg.AgriculturalFoodEnabled, specializedmodels.Moving: cfg.MovingRelocationEnabled, specializedmodels.Towing: cfg.TowingRecoveryEnabled}}})
	warehouseService := warehouseusecases.NewService(warehouseusecases.Options{Pool: pool, Repository: warehouserepos.NewRepository(pool), Events: publisher, Proof: proofService, Restrictions: restrictionGate, Flags: warehousemodels.Flags{Warehouses: cfg.WarehousesEnabled, Inventory: cfg.WarehouseInventoryEnabled, Fulfilment: cfg.FulfilmentEnabled, Dock: cfg.DockOperationsEnabled, Yard: cfg.YardOperationsEnabled, Terminal: cfg.TerminalTransfersEnabled, Returns: cfg.ReturnsEnabled, Workers: cfg.Section21WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}})
	walletHTTP := platformclients.New(platformclients.Options{ServiceName: "payment-wallet-service", BaseURL: walletCfg.BaseURL, Secret: walletCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	accountingCfg := cfg.Clients["accounting-service"]
	accountingHTTP := platformclients.New(platformclients.Options{ServiceName: "accounting-service", BaseURL: accountingCfg.BaseURL, Secret: accountingCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	notificationHTTP := platformclients.New(platformclients.Options{ServiceName: "notification-service", BaseURL: notificationCfg.BaseURL, Secret: notificationCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	supportHTTP := platformclients.New(platformclients.Options{ServiceName: "support-dispute-service", BaseURL: supportCfg.BaseURL, Secret: supportCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	financePosting := financialPostingAdapter{wallet: walletPostingAdapter{client: walletHTTP}, accounting: accountingPostingAdapter{client: accountingHTTP}}
	financeOperations := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: publisher, Media: contracts.Media, Wallet: financePosting, Approvals: NewApprovalGate(approvalService), Flags: financeopsmodels.Flags{Invoices: cfg.InvoicesEnabled, Receivables: cfg.ReceivablesEnabled, Expenses: cfg.ExpensesEnabled, Budgets: cfg.BudgetsEnabled, Compensation: cfg.CompensationEnabled, Payroll: cfg.PayrollEnabled, Settlements: cfg.SubcontractorSettlementsEnabled, Claims: cfg.ClaimsEnabled, Posting: cfg.FinancePostingEnabled, Workers: cfg.Section22WorkersEnabled, KillSwitch: cfg.IntegrationsKillSwitch}, InvoiceOverdueLocalHour: cfg.InvoiceOverdueLocalHour})
	communicationsService, engagementService := newSection23Services(cfg, pool, publisher, contracts.Media, supportCaseAdapter{client: supportHTTP}, notificationDeliveryAdapter{client: notificationHTTP})
	if cfg.CommunicationsEnabled && cfg.Section23WorkersEnabled && !cfg.IntegrationsKillSwitch {
		organizations.SetVerificationNotices(verificationNotices(communicationsService))
	}
	authorizer := accesscontrol.NewAuthorizer(roles, entryCache, cfg.AuthorizationCacheTTL)
	searchService := BuildSearchService(cfg, pool, authorizer, metrics)
	shipmentsService := BuildShipmentsService(cfg, pool, metrics, publisher)
	// Section 15 order approval is bound to the WP9 approval framework, and
	// cancelling an order withdraws its not-yet-executing shipments and
	// pending provider offers in the same transaction.
	ordersService := BuildOrdersService(cfg, pool, metrics, publisher, searchService).
		WithApprovals(NewOrdersApprovalAdapter(approvalService, eligibilityService)).
		WithDependentWork(NewOrdersDependentWorkAdapter(ordersrepos.NewRepository(pool),
			shipmentsrepos.NewRepository(pool), privaterepos.NewRepository(pool), publisher)).
		// Section 66 ORD-001: an order may be created with its stops,
		// shipments, cargo and packages in one transaction.
		WithNestedShipments(NewOrdersNestedShipmentsAdapter(shipmentsService, BuildPackagesService(cfg, pool, publisher, contracts.Media)))
	exportsService := BuildExportsService(cfg, pool, publisher, metrics, searchService,
		shipmentsService, workforceService, assetsService, warehouseService,
		safetyOperations, financeOperations, engagementService)
	synchronizationService := synchronization.New(pool, synchronization.Flags{
		Enabled: cfg.SynchronizationEnabled, WorkerEnabled: cfg.SynchronizationWorkerEnabled,
		KillSwitch: cfg.SynchronizationKillSwitch || cfg.IntegrationsKillSwitch,
	})
	registerSection26Authorities(cfg, metrics, synchronizationService, supportCaseAdapter{client: supportHTTP})
	// Section 66 COMP-002: a consumed verification revocation restricts the
	// provider or asset and withdraws its open private assignments.
	synchronizationService.WithRevocationHandler(NewVerificationRevocationAdapter(complianceService, privateOperations))
	fleetPartnerService := fleetpartnerusecases.NewService(pool,
		fleetpartnerrepositories.NewRepository(pool),
		fleetPartnerMembershipReader{repo: providerrepos.NewRepository(pool)},
		audit.NewRecorder(),
		events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		fleetpartnerusecases.Flags{
			OperatingModeEnforcement: cfg.FleetOperatingModeEnforcementEnabled,
			CompensationResolver:     cfg.FleetCompensationResolverEnabled,
			ResolverMode:             cfg.FleetCompensationResolverMode,
			CompletedWorkProjection:  cfg.FleetCompletedWorkProjectionEnabled,
			SettlementInstruction:    cfg.FleetSettlementInstructionEnabled,
			TypedFinancialVisibility: cfg.FleetTypedFinancialVisibilityEnabled,
		})
	// FLEET-13.11: instructions are delivered to payment-wallet through the
	// financeops posting machinery (flags and kill switch enforced there).
	fleetPartnerService.SetSettlementSubmitter(ManagedSettlementSubmitter{Finance: financeOperations})

	return &Components{
		SecurityEvents: securityRecorder,
		Pool:           pool,
		Metrics:        metrics,
		CompanyWallet: BuildCompanyWalletService(cfg, pool, metrics, publisher, approvalService,
			eligibilityService, financeService),
		CRM:               BuildCRMService(cfg, pool, metrics, publisher, approvalService),
		ServiceCatalog:    BuildServiceCatalogService(cfg, pool, metrics, publisher),
		Orders:            ordersService,
		Shipments:         shipmentsService,
		Packages:          BuildPackagesService(cfg, pool, publisher, contracts.Media),
		Manifests:         BuildManifestsService(cfg, pool, publisher),
		RecurringOrders:   BuildRecurringOrdersService(cfg, pool, publisher, searchService),
		BulkImports:       BuildBulkImportsService(cfg, pool, publisher, metrics, workforceService, assetsService, warehouseService, searchService),
		PrivateOperations: privateOperations,
		DispatchControl:   dispatchControl,
		Workforce:         workforceService,
		Assets:            assetsService,
		Inspections:       section18.Inspections,
		Maintenance:       section18.Maintenance,
		Fuel:              section18.Fuel,
		Compliance:        complianceService,
		SafetyOperations:  safetyOperations,
		Proof:             proofService,
		Specialized:       specializedService,
		Warehouse:         warehouseService,
		FinanceOperations: financeOperations,
		Engagement:        engagementService,
		Analytics:         NewAnalyticsService(cfg, pool, publisher, engagementService, communicationsService),
		Governance:        NewGovernanceServiceWith(cfg, pool, publisher, sessions, securityRecorder, exportsService),
		Communications:    communicationsService,
		Marketplace:       BuildMarketplaceService(cfg, pool, metrics),
		FleetPartner:      fleetPartnerService,
		Search:            searchService,
		Exports:           exportsService,
		Synchronization:   synchronizationService,
		Idempotency:       idempotency.NewStore(pool, 0),
		Limiter:           limiter,
		Documents:         BuildDocumentService(cfg, pool, metrics, publisher),
		Auth:              authService,
		Staff:             staffService,
		Organizations:     organizations,
		Providers:         providers,
		Resolver:          staffusecases.NewMembershipResolver(members, organizations),
		Authorizer:        authorizer,
		Sessions:          sessions,
		Challenges:        challenges,
		Invitations:       invitations,
		ProviderRepo:      providerRepo,
		Contracts:         contracts,
		Safety:            safetyService,
		Finance:           financeService,
		Eligibility:       eligibilityService,
		Approvals:         approvalService,
	}
}

type fleetPartnerMembershipReader struct {
	repo *providerrepos.Repository
}

func (r fleetPartnerMembershipReader) FindLiveByProvider(ctx context.Context, providerService, providerID string) (fleetpartnermodels.ProviderMembership, error) {
	membership, err := r.repo.FindLiveByProvider(ctx, nil, providerService, providerID)
	if err != nil {
		if errors.Is(err, providerrepos.ErrNotFound) {
			return fleetpartnermodels.ProviderMembership{}, fleetpartnermodels.ErrNotFound
		}
		return fleetpartnermodels.ProviderMembership{}, err
	}
	return fleetpartnermodels.ProviderMembership{
		ID:               membership.ID,
		OrganizationID:   membership.OrganizationID,
		ProviderService:  membership.ProviderService,
		ServiceCategory:  membership.ServiceCategory,
		RelationshipType: membership.RelationshipType,
		Status:           membership.Status,
		Version:          membership.Version,
	}, nil
}

type complianceRestrictionGate struct{ service *complianceusecases.Service }

func (g complianceRestrictionGate) Restricted(ctx context.Context, org, typ, ref string) (bool, error) {
	if g.service == nil {
		return false, errors.New("compliance restriction service unavailable")
	}
	v, err := g.service.CheckSubject(ctx, org, typ, ref)
	return !v.Eligible, err
}

// BuildDocumentService assembles the WP10 document domain.
//
// The media client is built only when it is fully configured. A nil client is
// deliberate rather than a placeholder: every path that needs an authoritative
// answer about a file then fails closed with "unavailable", which is honest,
// instead of proceeding on a guess.
func BuildDocumentService(cfg config.Config, pool *pgxpool.Pool,
	metrics *observability.Metrics, publisher documentusecases.EventPublisher) *documentusecases.Service {
	mediaCfg := cfg.Clients["media-file-service"]
	var media platformclients.MediaAuthority
	if !cfg.IntegrationsKillSwitch && mediaCfg.Configured() {
		media = platformclients.NewMediaFileClient(platformclients.Options{
			ServiceName: "media-file-service",
			BaseURL:     mediaCfg.BaseURL,
			Secret:      mediaCfg.Secret,
			Timeout:     cfg.HTTPClientTimeout,
			Metrics:     metrics,
			Environment: cfg.AppEnv,
			MaxRetries:  cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
			Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
		})
	}

	return documentusecases.NewService(documentusecases.Options{
		Pool:        pool,
		Documents:   documentrepos.NewRepository(pool),
		Media:       media,
		Events:      publisher,
		Eligibility: eligibilityrepos.NewRepository(pool),
		Memberships: NewDocumentsMembershipLookup(providerrepos.NewRepository(pool)),
		Metrics:     metrics,
		Flags: documentusecases.Flags{
			WritesEnabled:         cfg.DocumentsWritesEnabled,
			DownloadEnabled:       cfg.DocumentsDownloadEnabled,
			EventIngestionEnabled: cfg.DocumentsEventIngestionEnabled,
			KillSwitch:            cfg.DocumentsKillSwitch || cfg.IntegrationsKillSwitch,
		},
		StaleAfter:              cfg.DocumentProjectionStaleAfter,
		MaxDownloadBytes:        cfg.DocumentsMaxDownloadBytes,
		SelfVerificationAllowed: cfg.DocumentsSelfVerification,
	})
}

func BuildFinanceService(cfg config.Config, pool *pgxpool.Pool, metrics *observability.Metrics) *financeusecases.Service {
	if cfg.IntegrationsKillSwitch || cfg.FinanceExecutionKillSwitch {
		return nil
	}
	walletCfg := cfg.Clients["payment-wallet-service"]
	if !walletCfg.Configured() {
		return nil
	}
	client := platformclients.NewWalletClient(platformclients.Options{ServiceName: "payment-wallet-service", BaseURL: walletCfg.BaseURL, Secret: walletCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: metrics, Environment: cfg.AppEnv, MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax, Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold}})
	return financeusecases.NewService(financerepos.NewRepository(pool), client, events.NewDomainPublisher(events.NewOutboxRepository(pool)))
}

// Registrars builds the route registrars for the router.
func (c *Components) Registrars(cfg config.Config) (public RouteRegistrar, identity RouteRegistrar, tenantScoped RouteRegistrar) {
	authHandler := authhttp.NewHandler(c.Auth, cfg.ContactSecret, cfg.BrowserPolicy).
		WithOrganizationScope(StepUpOrganizationScope(c.Sessions, c.Resolver))
	corporateHandler := orghttp.NewHandler(c.Organizations, c.Staff, c.Providers, c.Authorizer, c.Sessions).WithIdempotency(c.Idempotency)

	public = func(group *gin.RouterGroup) {
		authHandler.RegisterPublicRoutes(group)
	}
	identity = func(group *gin.RouterGroup) {
		authHandler.RegisterAuthenticatedRoutes(group)
		corporateHandler.RegisterOnboardingRoutes(group)
	}
	safetyHandler := safetyhttp.NewHandler(c.Safety, c.Authorizer)
	// The finance operator routes are mounted whenever the service exists.
	// Where the Wallet client is unconfigured the routes still answer, and they
	// answer "unavailable" — an absent integration must be visible rather than
	// silently missing from the API surface.
	financeHandler := financehttp.NewOperatorHandler(c.Finance, c.Authorizer)
	eligibilityHandler := eligibilityhttp.NewHandler(c.Eligibility, c.Authorizer)
	approvalHandler := approvalhttp.NewHandler(c.Approvals, c.Authorizer)
	// The document routes are mounted whenever the service exists. Where the
	// media client is unconfigured they still answer, and they answer
	// "unavailable" — an absent integration must be visible rather than
	// silently missing from the API surface.
	documentHandler := documenthttp.NewHandler(c.Documents, c.Authorizer)
	// Section 13 routes are mounted whenever the service exists. With the flags
	// off they answer not-found rather than disappearing from the surface, so a
	// disabled capability is observable instead of indistinguishable from a
	// deployment that never had it.
	companyWalletHandler := wallethttp.NewHandler(c.CompanyWallet, c.Authorizer)
	// Section 14 routes follow the same rule: mounted whenever the service
	// exists, answering not-found with the flags off, so a disabled capability
	// is observable rather than indistinguishable from a deployment that never
	// had it.
	crmHandler := crmhttp.NewHandler(c.CRM, c.Authorizer)
	// Section 15 routes follow the same rule as Section 14: mounted whenever
	// the service exists, answering not-found with the flag off.
	catalogHandler := cataloghttp.NewHandler(c.ServiceCatalog, c.Authorizer)
	ordersHandler := ordershttp.NewHandler(c.Orders, c.Authorizer).WithIdempotency(c.Idempotency)
	shipmentsHandler := shipmentshttp.NewHandler(c.Shipments, c.Authorizer, c.Idempotency)
	packagesHandler := packageshttp.NewHandler(c.Packages, c.Authorizer, c.Idempotency)
	manifestsHandler := manifestshttp.NewHandler(c.Manifests, c.Authorizer, c.Idempotency)
	recurringHandler := recurringhttp.NewHandler(c.RecurringOrders, c.Authorizer, c.Idempotency)
	bulkHandler := bulkhttp.NewHandler(c.BulkImports, c.Authorizer, c.Idempotency)
	privateHandler := privatehttp.NewHandler(c.PrivateOperations, c.Authorizer, c.Idempotency)
	section16 := c.section16()
	workforceHandler := workforcehttp.NewHandler(c.Workforce, c.Authorizer, c.Idempotency)
	assetsHandler := assetshttp.NewHandler(c.Assets, c.Authorizer, c.Idempotency)
	inspectionsHandler := inspectionshttp.NewHandler(c.Inspections, c.Authorizer, c.Idempotency)
	maintenanceHandler := maintenancehttp.NewHandler(c.Maintenance, c.Authorizer, c.Idempotency)
	fuelHandler := fuelhttp.NewHandler(c.Fuel, c.Authorizer, c.Idempotency)
	complianceHandler := compliancehttp.NewHandler(c.Compliance, c.Authorizer, c.Idempotency)
	safetyOperationsHandler := safetyfeature.NewOperationsHandler(c.SafetyOperations, c.Authorizer, c.Idempotency)
	proofHandler := proofhttp.NewHandler(c.Proof, c.Authorizer, c.Idempotency)
	specializedHandler := specializedhttp.NewHandler(c.Specialized, c.Authorizer, c.Idempotency)
	warehouseHandler := warehousehttp.NewHandler(c.Warehouse, c.Authorizer, c.Idempotency)
	financeOperationsHandler := financeopshttp.NewHandler(c.FinanceOperations, c.Authorizer, c.Idempotency)
	engagementHandler := engagementhttp.NewHandler(c.Engagement, c.Authorizer, c.Idempotency)
	communicationsHandler := communicationshttp.NewHandler(c.Communications, c.Authorizer, c.Idempotency)
	analyticsHandler := analyticshttp.NewHandler(c.Analytics, c.Authorizer, c.Idempotency)
	governanceHandler := governancehttp.NewHandler(c.Governance, c.Authorizer, c.Idempotency)
	searchHandler := searchhttp.NewHandler(c.Search, c.Authorizer)
	exportsHandler := exportshttp.NewHandler(c.Exports, c.Authorizer, c.Idempotency)
	synchronizationHandler := synchronization.NewHandler(c.Synchronization, c.Authorizer)
	// X4 (gap 60-8): realtime tokens for staff watching their organization's
	// realtime audience in notification-service.
	notificationClient := cfg.Clients["notification-service"]
	realtimeHandler := realtime.NewHandler(&realtime.Notifier{BaseURL: notificationClient.BaseURL, Secret: notificationClient.Secret,
		Client: &http.Client{Timeout: cfg.DownstreamWriteTimeout + time.Second}}, cfg.RealtimeAudiencesEnabled, c.Authorizer)
	// Section 27 background-jobs/scheduled-tasks operator surface. Mounted
	// whenever the pool exists, same rule as every other feature: a disabled
	// worker still leaves its job/task rows readable, so an operator can
	// always see queue state even with FLEET_PARTNER_WORKER_ENABLED off.
	backgroundOpsHandler := backgroundopshttp.NewHandler(jobs.NewQueue(c.Pool), scheduler.NewRepository(c.Pool), c.Authorizer)
	// Section 28 audit-log read surface. Mounted whenever the pool exists;
	// the underlying table and its append-only trigger have existed since
	// migration 000001, this is only the first HTTP read path onto it.
	auditHandler := audithttp.NewHandler(auditrepos.NewRepository(c.Pool), c.Authorizer)
	// Section 28 generic (non-document) legal hold. Mounted whenever the
	// pool exists, same rule as every other feature in this composition
	// root.
	// Section 28 step-up enforcement: both legal-hold and security-settings
	// mutations verify a caller-supplied step-up reference against the auth
	// feature's own authoritative grants (never a second, parallel MFA
	// check) whenever the target organization's own security settings say
	// MFA is required for sensitive actions -- see
	// docs/section28-security-privacy-audit.md.
	stepUpVerifier := stepUpAdapter{auth: c.Auth}
	securitySettingsService := securitysettingsusecases.NewService(c.Pool, stepUpVerifier)
	integrationService := integrationsusecases.NewService(integrationsusecases.Options{
		Store: integrationsrepos.NewRepository(c.Pool), Publisher: events.NewDomainPublisher(events.NewOutboxRepository(c.Pool)), Config: cfg, Metrics: c.Metrics, StepUp: stepUpVerifier,
		SecurityPolicy: securitySettingsService,
	})
	c.Integrations = integrationService
	integrationHandler := integrationshttp.NewHandler(integrationService, c.Authorizer)

	// Section 10: the organization-member layer. One person, several provider
	// identities, each still owned by the service that issued it. The authority
	// adapter is what keeps that true -- Fleet resolves a provider with its
	// owning service before recording a link and never mints one itself.
	managedMemberHandler := managedmembershttp.NewHandler(managedmembersusecases.NewService(managedmembersusecases.Options{
		Repository: managedmembersrepositories.NewRepository(c.Pool),
		Bind:       ManagedMembersRepositoryBinder,
		Authority:  BuildProviderAuthorityAdapter(c.Contracts),
		Enabled:    cfg.MultiServiceProviderLinksEnabled,
		Pool:       c.Pool,
		Events:     events.NewDomainPublisher(events.NewOutboxRepository(c.Pool)),
	}), c.Authorizer, c.Idempotency)
	legalHoldService := legalholdusecases.NewService(c.Pool, stepUpVerifier, securitySettingsService).
		WithEvents(events.NewDomainPublisher(events.NewOutboxRepository(c.Pool)))
	legalHoldHandler := legalholdhttp.NewHandler(legalHoldService, c.Authorizer)
	securitySettingsHandler := securitysettingshttp.NewHandler(securitySettingsService, c.Authorizer)
	retentionPolicyService := retentionpolicyusecases.NewService(c.Pool)
	retentionPolicyHandler := retentionpolicyhttp.NewHandler(retentionPolicyService, c.Authorizer)
	// Section 28 executable retention: real archive/anonymize execution
	// behind retentionPolicyService's existing configuration and
	// legalHoldService's existing hold system (both untouched -- see
	// internal/platform/retentionexec's package doc for the closed
	// executor allowlist this stays within). retentionRunner is also
	// exposed on Components so cmd/main.go can register its durable-job
	// handler on the worker when FLEET_PARTNER_RETENTION_EXECUTION_ENABLED
	// is set -- same opt-in-by-default posture as
	// ServiceCredentialScopingEnabled: a deployment that has not reviewed
	// which organizations/classes this would touch should see zero
	// behavior change.
	//
	// The three classes registered below each require a real external
	// confirmation dependency (see internal/platform/retentionexec's own
	// NewExpiredExportExecutor/NewSupersededProjectionExecutor/
	// NewSupportMetadataExecutor doc comments: a nil port makes
	// FindCandidates return nothing, fail closed, never silently
	// permissive) -- so each is registered ONLY when its real production
	// dependency is actually configured. c.Contracts.Media (built in
	// BuildComponents) is deliberately NOT reused here: it is typed
	// platformclients.MediaContract, a narrower interface (GetFile,
	// Configured only) than the RequestDeletion/ReadDeletionState surface
	// this executor needs, so a real *platformclients.MediaFileClient is
	// built fresh, the exact same construction BuildDocumentService
	// already uses for the identical reason. The support-dispute-service
	// client is likewise rebuilt fresh, mirroring BuildComponents' own
	// supportHTTP construction line for line -- Registrars already
	// reconstructs several services fresh from cfg/c.Pool rather than
	// reading BuildComponents' local variables (legalHoldService,
	// securitySettingsService, retentionPolicyService immediately above),
	// so this follows the method's own established convention rather than
	// inventing a new one. c.Synchronization IS reused directly (a real
	// Components field, already populated with registerSection26Authorities'
	// real authority registry). No test double anywhere in this block.
	// The three booleans are exposed on Components so cmd/main.go can
	// build a readiness check that fails closed -- not merely skips
	// registration silently -- when retention execution is enabled but
	// one of these is missing.
	retentionExecutors := []retentionexec.ClassExecutor{retentionexec.NewOrgContactExecutor()}
	retentionMediaCfg := cfg.Clients["media-file-service"]
	var retentionMedia retentionexec.ExportMediaDeleter
	if !cfg.IntegrationsKillSwitch && retentionMediaCfg.Configured() {
		retentionMedia = platformclients.NewMediaFileClient(platformclients.Options{
			ServiceName: "media-file-service", BaseURL: retentionMediaCfg.BaseURL,
			Secret: retentionMediaCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: c.Metrics, Environment: cfg.AppEnv,
			MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
			Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
		})
	}
	c.RetentionExpiredExportReady = retentionMedia != nil && retentionMedia.Configured()
	if c.RetentionExpiredExportReady {
		retentionExecutors = append(retentionExecutors, retentionexec.NewExpiredExportExecutor(retentionMedia))
	}
	retentionSupportCfg := cfg.Clients["support-dispute-service"]
	retentionSupportHTTP := platformclients.New(platformclients.Options{
		ServiceName: "support-dispute-service", BaseURL: retentionSupportCfg.BaseURL,
		Secret: retentionSupportCfg.Secret, Timeout: cfg.HTTPClientTimeout, Metrics: c.Metrics, Environment: cfg.AppEnv,
		MaxRetries: cfg.ExternalClientMaxRetries, RetryBackoffBase: cfg.ExternalClientRetryBackoffBase, RetryBackoffMax: cfg.ExternalClientRetryBackoffMax,
		Breaker: circuitbreaker.Config{FailureThreshold: cfg.CircuitBreakerFailureThreshold, ObservationWindow: cfg.CircuitBreakerObservationWindow, OpenDuration: cfg.CircuitBreakerOpenDuration, HalfOpenProbes: cfg.CircuitBreakerHalfOpenProbes, SuccessThreshold: cfg.CircuitBreakerSuccessThreshold},
	})
	c.RetentionSupportMetadataReady = !cfg.IntegrationsKillSwitch && retentionSupportCfg.Configured()
	if c.RetentionSupportMetadataReady {
		retentionExecutors = append(retentionExecutors,
			retentionexec.NewSupportMetadataExecutor(retentionSupportAuthorityAdapter{port: supportCaseAdapter{client: retentionSupportHTTP}}))
	}
	// cfg.SynchronizationEnabled is checked in addition to
	// AuthorityConfigured(): registerSection26Authorities populates the
	// authority registry whenever media/support are configured,
	// independent of this flag (it gates only ApplyTx's own event
	// ingestion), so checking AuthorityConfigured() alone would let this
	// executor activate even for a deployment that has deliberately left
	// synchronization itself disabled -- a disabled base feature must
	// never implicitly enable a dependent one.
	c.RetentionSupersededProjectionReady = cfg.SynchronizationEnabled &&
		c.Synchronization != nil && c.Synchronization.AuthorityConfigured()
	if c.RetentionSupersededProjectionReady {
		retentionExecutors = append(retentionExecutors,
			retentionexec.NewSupersededProjectionExecutor(retentionSynchronizationAuthorityAdapter{service: c.Synchronization}))
	}
	retentionRunner := retentionexec.NewRunner(c.Pool,
		retentionExecutors,
		legalHoldService, retentionDaysAdapter{policy: retentionPolicyService}, nil, 0).
		WithEvents(events.NewDomainPublisher(events.NewOutboxRepository(c.Pool)))
	// Exposed on the receiver (not just a local var) so cmd/main.go, which
	// calls Registrars before it wires up the job worker, can read
	// components.RetentionRunner to register the durable-job handler.
	c.RetentionRunner = retentionRunner
	// Privacy settings (spec 59.10) view the same retention store the runner
	// enforces, so they attach once the executors are registered.
	if c.Governance != nil {
		c.Governance.WithPrivacyRetention(NewGovernancePrivacyRetention(c.Pool, retentionRunner))
	}
	retentionExecutionHandler := retentionexecutionhttp.NewHandler(
		retentionexec.NewAdministrator(c.Pool, retentionRunner, jobs.NewQueue(c.Pool),
			stepUpVerifier, securitySettingsService, nil),
		c.Authorizer)

	// ============================================================
	// DASHBOARD ROUTES - ADDED FOR PRODUCTION DASHBOARD
	// ============================================================
	dashboardService := dashboardusecases.NewService(c.Pool, section16.Dispatch)
	dashboardHandler := dashboardhttp.NewHandler(dashboardService, c.Authorizer)

	// ============================================================
	// MARKETPLACE CORPORATE ROUTES - FLEET MANAGER SURFACE
	//
	// The marketplace usecases and repositories have existed since the
	// feature was first written, but only the internal (HMAC service-to-
	// service) HTTP layer was ever mounted. This constructs the corporate
	// (Bearer + tenant-scoped) handler so the Fleet manager's web app can
	// list offers, accept or decline them for the organization, and
	// manage the resulting assignment.
	//
	// Feature flags: the write paths (accept, assign, cancel, reassign)
	// consult the marketplace Flags (OrganizationAcceptEnabled,
	// AssignmentEnabled, ReassignmentEnabled) on the Service. Those flags
	// are wired by BuildMarketplaceService; when they are off the write
	// endpoints return an "unavailable" error. The read endpoints do not
	// consult any flag and work as soon as the marketplace.read permission
	// is seeded.
	// ============================================================
	marketplaceHandler := marketplacehttp.NewHandler(c.Marketplace, c.Authorizer, c.Idempotency)
	fleetPartnerHandler := fleetpartnerhttp.NewHandler(c.FleetPartner, c.Authorizer, allowedFleetPartnerCallers(cfg))
	// Staff chat and calls with the company's drivers, per assignment.
	var driverChat fleetchathttp.Client
	if chat := cfg.Clients["communication-service"]; chat.Configured() {
		driverChat = commcontract.Client{BaseURL: chat.BaseURL, ServiceName: config.ServiceName, Secret: chat.Secret,
			HTTPClient: &http.Client{Timeout: 15 * time.Second}}
	}
	driverChatHandler := fleetchathttp.NewHandler(driverChat, c.Authorizer, c.Pool)

	tenantScoped = func(group *gin.RouterGroup) {
		corporateHandler.RegisterTenantRoutes(group)
		safetyHandler.RegisterTenantRoutes(group)
		financeHandler.RegisterTenantRoutes(group)
		eligibilityHandler.RegisterTenantRoutes(group)
		approvalHandler.RegisterTenantRoutes(group)
		documentHandler.RegisterTenantRoutes(group)
		companyWalletHandler.RegisterTenantRoutes(group)
		crmHandler.RegisterTenantRoutes(group)
		driverChatHandler.RegisterTenantRoutes(group)
		catalogHandler.RegisterTenantRoutes(group)
		ordersHandler.RegisterTenantRoutes(group)
		shipmentsHandler.RegisterTenantRoutes(group)
		packagesHandler.RegisterTenantRoutes(group)
		manifestsHandler.RegisterTenantRoutes(group)
		recurringHandler.RegisterTenantRoutes(group)
		bulkHandler.RegisterTenantRoutes(group)
		privateHandler.RegisterTenantRoutes(group)
		section16.RegisterTenantRoutes(group, c.Authorizer, c.Idempotency)
		workforceHandler.RegisterTenantRoutes(group)
		assetsHandler.RegisterTenantRoutes(group)
		inspectionsHandler.RegisterTenantRoutes(group)
		maintenanceHandler.RegisterTenantRoutes(group)
		fuelHandler.RegisterTenantRoutes(group)
		complianceHandler.RegisterTenantRoutes(group)
		safetyOperationsHandler.RegisterTenantRoutes(group)
		proofHandler.RegisterTenantRoutes(group)
		specializedHandler.RegisterTenantRoutes(group)
		warehouseHandler.RegisterTenantRoutes(group)
		financeOperationsHandler.RegisterTenantRoutes(group)
		engagementHandler.RegisterTenantRoutes(group)
		communicationsHandler.RegisterTenantRoutes(group)
		analyticsHandler.RegisterTenantRoutes(group)
		governanceHandler.RegisterTenantRoutes(group)
		searchHandler.RegisterTenantRoutes(group)
		exportsHandler.RegisterTenantRoutes(group)
		synchronizationHandler.RegisterTenantRoutes(group)
		realtimeHandler.RegisterTenantRoutes(group)
		backgroundOpsHandler.RegisterTenantRoutes(group)
		auditHandler.RegisterTenantRoutes(group)
		legalHoldHandler.RegisterTenantRoutes(group)
		securitySettingsHandler.RegisterTenantRoutes(group)
		retentionPolicyHandler.RegisterTenantRoutes(group)
		retentionExecutionHandler.RegisterTenantRoutes(group)
		integrationHandler.RegisterTenantRoutes(group)
		managedMemberHandler.RegisterTenantRoutes(group)
		// ============================================================
		// DASHBOARD ROUTES - REGISTERED HERE
		// ============================================================
		dashboardHandler.RegisterTenantRoutes(group)
		// ============================================================
		// MARKETPLACE CORPORATE ROUTES - REGISTERED HERE
		// ============================================================
		marketplaceHandler.RegisterTenantRoutes(group)
		fleetPartnerHandler.RegisterTenantRoutes(group)
		// Rate limiting for every route registered above, including these
		// four, is no longer applied per-feature here: middleware.
		// GlobalRateLimit (internal/app/app.go, mounted once per route
		// class — public/tenantScoped/internal) now classifies every
		// request by internal/platform/riskregistry by its actual
		// method+FullPath(), covering the full ~250-route surface rather
		// than four hand-wrapped features. See
		// docs/section28-security-privacy-audit.md's "Rate limiting"
		// section for why per-route-class placement (not one single
		// router.Use) is required for identity-dimension keying to work.
	}
	return public, identity, tenantScoped
}

func allowedFleetPartnerCallers(cfg config.Config) []string {
	seen := map[string]bool{}
	var out []string
	add := func(value string) {
		for _, part := range strings.Split(value, ",") {
			name := strings.TrimSpace(part)
			if name != "" && !seen[name] {
				seen[name] = true
				out = append(out, name)
			}
		}
	}
	add(cfg.ProviderMembershipAllowedCallers)
	add(cfg.MarketplaceAllowedCallers)
	for _, name := range []string{"driver-dispatch-delivery-service", "driver-taxi-service", "driver-hauling-service"} {
		if !seen[name] {
			out = append(out, name)
		}
	}
	return out
}

// OrganizationAPIRoutes is the separately authenticated organization-client
// route class. Management remains on the corporate bearer/tenant route class;
// a client credential can never call its own creation or rotation endpoints.
func (c *Components) OrganizationAPIRoutes() RouteRegistrar {
	return func(group *gin.RouterGroup) {
		if c.Integrations != nil {
			integrationshttp.NewHandler(c.Integrations, nil).RegisterOrganizationAPIRoutes(group)
		}
	}
}

func (c *Components) OrganizationAPIAuth() gin.HandlerFunc {
	if c.Integrations == nil {
		return func(ctx *gin.Context) { ctx.AbortWithStatus(503) }
	}
	return integrationshttp.ClientAuthMiddleware(c.Integrations, integrationsmodels.ScopeIntegrationContextRead)
}

// CustomerRoutes mounts the unauthenticated customer quotation routes.
//
// They live on their own route class because they are reached with a secure
// link rather than a corporate session: no bearer token, no tenant resolution,
// and the token itself is the entire authorization decision.
func (c *Components) CustomerRoutes() RouteRegistrar {
	handler := crmhttp.NewPublicHandler(c.CRM, c.Limiter)
	return func(group *gin.RouterGroup) {
		handler.RegisterPublicRoutes(group)
	}
}

// InternalCRMRoutes mounts the HMAC-authenticated CRM ingestion routes.
func (c *Components) InternalCRMRoutes() RouteRegistrar {
	handler := crmhttp.NewInternalHandler(c.CRM)
	return func(group *gin.RouterGroup) {
		handler.RegisterInternalRoutes(group)
	}
}

// InternalPrivateOperationsRoutes mounts provider decision routes only on the
// HMAC-authenticated service surface. Corporate users cannot reach them.
func (c *Components) InternalPrivateOperationsRoutes() RouteRegistrar {
	handler := privatehttp.NewHandler(c.PrivateOperations, c.Authorizer, c.Idempotency)
	return func(group *gin.RouterGroup) {
		handler.RegisterInternalRoutes(group)
	}
}

// InternalSection16Routes mounts authoritative Dispatch/Hauling tracking
// ingestion only on the HMAC-authenticated internal surface.
func (c *Components) InternalSection16Routes() RouteRegistrar {
	handler := trackinghttp.NewHandler(c.section16().Tracking, c.Authorizer)
	return func(group *gin.RouterGroup) { handler.RegisterInternalRoutes(group) }
}

// InternalSection22To23Routes mounts payment, support-event and SLA ingestion
// only on the HMAC-authenticated service surface.
func (c *Components) InternalSection22To23Routes(cfg config.Config) RouteRegistrar {
	financeHandler := financeopshttp.NewInternalHandler(c.FinanceOperations)
	// W7: support.case.changed arrives from support-dispute-service; the
	// route now refuses any other authenticated caller.
	engagementHandler := engagementhttp.NewInternalHandler(c.Engagement).
		WithSupportEventCallers(cfg.SupportEventsAllowedCallers)
	return func(group *gin.RouterGroup) {
		financeHandler.RegisterInternalRoutes(group)
		engagementHandler.RegisterInternalRoutes(group)
	}
}

// InternalProviderSelfServiceRoutes mounts the provider self-service surface
// on the HMAC-authenticated internal route class: the provider's own
// sub-wallet, statement and withdrawal request (FLEET-13.7, Section 13) and
// own schedule, qualifications, training and performance (FLEET-17.15, spec
// 46.2). Providers never call Fleet directly; their owning provider service
// calls these routes for them. The caller allowlist is the existing
// PROVIDER_MEMBERSHIP_ALLOWED_CALLERS -- the same owning services that read
// a provider's membership summary -- and the resolver additionally requires
// the caller to be an owning provider service. Returns nil (nothing mounted)
// when no caller is allowlisted.
func (c *Components) InternalProviderSelfServiceRoutes(cfg config.Config) RouteRegistrar {
	callers := splitCallers(cfg.ProviderMembershipAllowedCallers)
	if len(callers) == 0 || c.Providers == nil {
		return nil
	}
	resolver := providershttp.NewSelfResolver(c.Providers, callers)
	return func(group *gin.RouterGroup) {
		if c.CompanyWallet != nil {
			wallethttp.NewHandler(c.CompanyWallet, c.Authorizer).RegisterProviderRoutes(group, resolver)
		}
		if c.Workforce != nil {
			workforcehttp.RegisterInternalProviderRoutes(group, workforcehttp.NewInternalProviderHandler(c.Workforce, resolver))
		}
		// Section 58.2 (X1): the provider marks themselves temporarily
		// unavailable / available, through the same membership transition
		// as the company routes.
		providershttp.RegisterSelfAvailabilityRoutes(group, providershttp.NewSelfAvailabilityHandler(c.Providers, resolver))
	}
}

func splitCallers(raw string) []string {
	var out []string
	for _, part := range strings.Split(raw, ",") {
		if name := strings.TrimSpace(part); name != "" {
			out = append(out, name)
		}
	}
	return out
}

func (c *Components) InternalFleetPartnerRoutes(cfg config.Config) RouteRegistrar {
	handler := fleetpartnerhttp.NewHandler(c.FleetPartner, c.Authorizer, allowedFleetPartnerCallers(cfg))
	return func(group *gin.RouterGroup) {
		handler.RegisterInternalRoutes(group)
	}
}

// redisCounter adapts go-redis to the rate-limit counter port with a
// mandatory TTL on every key.
type redisCounter struct {
	client *redis.Client
}

func (r redisCounter) Incr(ctx context.Context, key string, window time.Duration) (int64, error) {
	pipe := r.client.TxPipeline()
	incr := pipe.Incr(ctx, key)
	// Start the window's clock once. Re-arming the expiry on every hit turned
	// the fixed window into one that never closed for a steady caller (a
	// rider app polling its offers), so its count climbed past the limit and
	// every later request was refused until the polling stopped.
	pipe.ExpireNX(ctx, key, window)
	if _, err := pipe.Exec(ctx); err != nil {
		return 0, err
	}
	return incr.Val(), nil
}

// InternalPlatformEventRoutes mounts POST /platform-events (W7, gap 60-2):
// provider.availability.changed, provider.verification.changed and
// vehicle.verification.changed from the owning services.
func (c *Components) InternalPlatformEventRoutes(cfg config.Config) RouteRegistrar {
	if c.Synchronization == nil || len(cfg.PlatformEventsAllowedCallers) == 0 {
		return func(*gin.RouterGroup) {}
	}
	handler := synchronization.NewPlatformEventHandler(c.Synchronization, cfg.PlatformEventsAllowedCallers)
	return handler.RegisterInternalRoutes
}
