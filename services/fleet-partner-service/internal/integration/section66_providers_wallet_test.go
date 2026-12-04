package integration_test

// Section 66 traceability tests for managed-provider identity, membership
// and the provider sub-wallet (PROV-*, WAL-*, BC-*). Each test names the
// Section 66 ID whose required result it proves.

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/orgprovider"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	authclients "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/clients"
	walletusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/usecases"
	financerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/repositories"
	financeusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/usecases"
	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	providerrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/repositories"
	providerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// section66Wallet is payment-wallet-service for the provider lifecycle. It
// counts every mutating call (an Ensure* or a closure command), keeps one
// account per idempotency key exactly as Wallet does, and can lose the
// response to the first sub-wallet request after committing it.
type section66Wallet struct {
	mu                 sync.Mutex
	accounts           map[string]string // idempotency key -> account id
	ensureCalls        []string          // idempotency keys, in order
	mutations          int
	loseFirstSubWallet bool
	available, pending *int64
	readErr            error
}

func newSection66Wallet() *section66Wallet {
	return &section66Wallet{accounts: map[string]string{}}
}

func (w *section66Wallet) Configured() bool { return true }

func (w *section66Wallet) EnsureOrganizationWallet(context.Context, platformclients.CallMeta, platformclients.WalletProvisionRequest) (platformclients.WalletAccount, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.mutations++
	return platformclients.WalletAccount{AccountID: "fwal_s66", Status: "ACTIVE", SourceVersion: 1}, nil
}

func (w *section66Wallet) EnsureProviderSubWallet(_ context.Context, _ platformclients.CallMeta, request platformclients.WalletProvisionRequest) (platformclients.WalletAccount, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.mutations++
	w.ensureCalls = append(w.ensureCalls, request.IdempotencyKey)
	id, seen := w.accounts[request.IdempotencyKey]
	if !seen {
		id = "fear_s66_" + uuid.NewString()[:8]
		w.accounts[request.IdempotencyKey] = id
	}
	if w.loseFirstSubWallet && len(w.ensureCalls) == 1 {
		// The account was created, but the response timed out.
		return platformclients.WalletAccount{}, &platformclients.Error{Service: "payment-wallet-service", Outcome: platformclients.OutcomeUnknown}
	}
	return platformclients.WalletAccount{AccountID: id, Status: "ACTIVE", SourceVersion: 1}, nil
}

func (w *section66Wallet) ReadAccount(_ context.Context, _ platformclients.CallMeta, id string) (platformclients.WalletAccount, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.readErr != nil {
		return platformclients.WalletAccount{}, w.readErr
	}
	return platformclients.WalletAccount{AccountID: id, Status: "ACTIVE", SourceVersion: 1,
		AvailableMinor: w.available, PendingMinor: w.pending}, nil
}

func (w *section66Wallet) DisableForClosure(context.Context, platformclients.CallMeta, string, string) error {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.mutations++
	return nil
}

func (w *section66Wallet) mutationCount() int {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.mutations
}

func section66ProviderService(pool *pgxpool.Pool, contract platformclients.ProviderContract, category string, wallet platformclients.WalletContract, sender *authclients.FakeSender) *providerusecases.Service {
	return providerusecases.NewService(providerusecases.Options{
		Pool: pool, Providers: providerrepos.NewRepository(pool), Organizations: providerProvisioningOrganizationStub{},
		Contracts: platformclients.ContractSet{
			Providers: map[string]platformclients.ProviderContract{category: contract},
			Wallet:    wallet,
		},
		Eligibility:        newEligibilityService(pool, healthyAuthority("", "")),
		Sender:             sender,
		Events:             events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		InvitationSecret:   []byte("section66-provider-invitation-secret-32b"),
		DefaultCountryCode: "+234",
	})
}

func section66DispatchClient(owning *fakeOwningService) *platformclients.ManagedProviderClient {
	return platformclients.NewDispatchProviderClient(platformclients.Options{BaseURL: owning.server.URL,
		Secret: []byte(managedProviderSecret), Timeout: 5 * time.Second, Metrics: observability.NewMetrics()})
}

func section66Actor(organizationID string) tenant.Context {
	return tenant.Context{OrganizationID: organizationID, OrganizationUserID: "oru_s66", ActorType: tenant.ActorTypeOrganizationUser,
		ActorID: "oru_s66", RequestID: "req-s66", CorrelationID: "cor-s66"}
}

func section66Count(t *testing.T, pool *pgxpool.Pool, query string, args ...any) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(), query, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

// PROV-001: email and phone both resolve to the same existing provider. The
// existing identity is linked (nothing is provisioned) and exactly one
// membership is created; a second request for the same provider and service
// is refused as already linked (PROV-004) and creates no second membership.
func TestSection66_PROV001_SameProviderByEmailAndPhoneIsLinkedNotDuplicated(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	owning := newFakeOwningService(t, platformclients.CategoryDispatch, platformclients.DispatchManagedProviderBase)
	existing := "prv_s66_existing_" + randomHex()[:8]
	owning.providers[existing] = &fakeOwningProvider{email: "ada.s66@example.test", phone: "+2348035550001",
		accountState: orgprovider.AccountActive, version: 4}
	organization := createOrganization(t, pool, "S66 Link Co", "RC-S66-L-"+randomHex()[:6])
	seedEligibleOrganization(t, pool, organization.ID)
	wallet := newSection66Wallet()
	service := section66ProviderService(pool, section66DispatchClient(owning), platformclients.CategoryDispatch, wallet, &authclients.FakeSender{})

	result, err := service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: section66Actor(organization.ID),
		LegalName: "Ada Okafor", Email: "ADA.S66@example.test", Phone: "08035550001", ServiceCategory: platformclients.CategoryDispatch,
		RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov001-" + randomHex()})
	if err != nil {
		t.Fatalf("link existing provider: %v", err)
	}
	if result.Membership.ProviderID == nil || *result.Membership.ProviderID != existing ||
		result.Membership.OnboardingSource != providermodels.SourceLinked {
		t.Fatalf("membership = %+v, want the existing identity linked", result.Membership)
	}
	if len(owning.sponsored) != 0 || len(owning.providers) != 1 {
		t.Fatalf("a duplicate identity was provisioned: sponsored=%d providers=%d", len(owning.sponsored), len(owning.providers))
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_organization_provider_memberships WHERE organization_id=$1`, organization.ID); n != 1 {
		t.Fatalf("memberships = %d, want 1", n)
	}

	// PROV-004: the same provider and service role again, under a new key.
	_, err = service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: section66Actor(organization.ID),
		LegalName: "Ada Okafor", Email: "ada.s66@example.test", Phone: "+2348035550001", ServiceCategory: platformclients.CategoryDispatch,
		RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov004-" + randomHex()})
	if appStatus(err) != http.StatusConflict || appCode(err) != string(errorcodes.ProviderAlreadyManaged) {
		t.Fatalf("duplicate membership = %v, want 409 %s", err, errorcodes.ProviderAlreadyManaged)
	}
	if code, _, _ := errorcodes.Canonical(errorcodes.ProviderAlreadyManaged, http.StatusConflict); code != "provider_already_linked" {
		t.Fatalf("catalogue code = %s, want provider_already_linked", code)
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_organization_provider_memberships
		WHERE organization_id=$1 AND status NOT IN ('CANCELLED')`, organization.ID); n != 1 {
		t.Fatalf("live memberships after duplicate = %d, want 1", n)
	}
}

// PROV-002 (and the provider-mode half of PROV-005): no identity matches, so
// the owning service is asked exactly once to create an organization-
// sponsored, organization-managed identity, and the consent invitation is
// sent. A reconciliation pass afterwards provisions nothing more.
func TestSection66_PROV002_NoMatchProvisionsSponsoredIdentityOnceAndInvites(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	owning := newFakeOwningService(t, platformclients.CategoryDispatch, platformclients.DispatchManagedProviderBase)
	organization := createOrganization(t, pool, "S66 Sponsor Co", "RC-S66-S-"+randomHex()[:6])
	seedEligibleOrganization(t, pool, organization.ID)
	sender := &authclients.FakeSender{}
	service := section66ProviderService(pool, section66DispatchClient(owning), platformclients.CategoryDispatch, newSection66Wallet(), sender)

	result, err := service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: section66Actor(organization.ID),
		LegalName: "Bola Ade", Email: "bola.s66@example.test", Phone: "+2348035550002", ServiceCategory: platformclients.CategoryDispatch,
		RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov002-" + randomHex()})
	if err != nil {
		t.Fatalf("sponsored create: %v", err)
	}
	if len(owning.sponsored) != 1 || len(owning.providers) != 1 {
		t.Fatalf("sponsored=%d providers=%d, want exactly one identity", len(owning.sponsored), len(owning.providers))
	}
	request := owning.sponsored[0]
	if request.OnboardingMode != "ORGANIZATION_SPONSORED" || request.ProviderMode != providermodels.ProviderModeOrganizationManaged {
		t.Fatalf("sponsored request modes = %s/%s", request.OnboardingMode, request.ProviderMode)
	}
	if !result.InvitationSent || len(sender.SentInvitations) != 1 {
		t.Fatalf("invitation sent=%v messages=%d, want one invitation", result.InvitationSent, len(sender.SentInvitations))
	}
	if result.Membership.OnboardingSource != providermodels.SourceSponsored ||
		result.Membership.Status != providermodels.StatusPendingProviderAcceptance {
		t.Fatalf("membership = %s/%s", result.Membership.OnboardingSource, result.Membership.Status)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_provider_provisioning_sagas SET next_attempt_at=now() WHERE organization_id=$1`, organization.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := service.Reconcile(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if len(owning.sponsored) != 1 || len(owning.providers) != 1 || len(sender.SentInvitations) != 1 {
		t.Fatalf("reconciliation repeated work: sponsored=%d providers=%d invitations=%d",
			len(owning.sponsored), len(owning.providers), len(sender.SentInvitations))
	}
}

// PROV-003: the email belongs to one provider and the phone to another.
// The request fails atomically with 409 provider_identity_conflict and
// leaves nothing behind: no membership row (not even a cancelled shell), no
// saga, no invitation, no provisioning and no wallet command.
func TestSection66_PROV003_SplitIdentityIsAConflictAndCreatesNothing(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	owning := newFakeOwningService(t, platformclients.CategoryDispatch, platformclients.DispatchManagedProviderBase)
	owning.providers["prv_s66_email_"+randomHex()[:6]] = &fakeOwningProvider{email: "chi.s66@example.test", phone: "+2348035559991",
		accountState: orgprovider.AccountActive, version: 1}
	owning.providers["prv_s66_phone_"+randomHex()[:6]] = &fakeOwningProvider{email: "other.s66@example.test", phone: "+2348035550003",
		accountState: orgprovider.AccountActive, version: 1}
	organization := createOrganization(t, pool, "S66 Split Co", "RC-S66-X-"+randomHex()[:6])
	seedEligibleOrganization(t, pool, organization.ID)
	wallet := newSection66Wallet()
	sender := &authclients.FakeSender{}
	service := section66ProviderService(pool, section66DispatchClient(owning), platformclients.CategoryDispatch, wallet, sender)

	_, err := service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: section66Actor(organization.ID),
		LegalName: "Chi Obi", Email: "chi.s66@example.test", Phone: "+2348035550003", ServiceCategory: platformclients.CategoryDispatch,
		RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov003-" + randomHex()})
	if appStatus(err) != http.StatusConflict || appCode(err) != string(errorcodes.ProviderIdentityConflict) {
		t.Fatalf("split identity = %v, want 409 provider_identity_conflict", err)
	}
	for table, query := range map[string]string{
		"memberships": `SELECT count(*) FROM fleet_partner_organization_provider_memberships WHERE organization_id=$1`,
		"sagas":       `SELECT count(*) FROM fleet_partner_provider_provisioning_sagas WHERE organization_id=$1`,
		"invitations": `SELECT count(*) FROM fleet_partner_provider_invitations WHERE organization_id=$1`,
		"sub-wallets": `SELECT count(*) FROM fleet_partner_provider_subwallet_links WHERE organization_id=$1`,
	} {
		if n := section66Count(t, pool, query, organization.ID); n != 0 {
			t.Fatalf("%s after a split identity = %d, want 0", table, n)
		}
	}
	if len(owning.sponsored) != 0 || len(owning.links) != 0 || len(sender.SentInvitations) != 0 || wallet.mutationCount() != 0 {
		t.Fatalf("side effects: sponsored=%d links=%d invitations=%d wallet=%d",
			len(owning.sponsored), len(owning.links), len(sender.SentInvitations), wallet.mutationCount())
	}
}

// PROV-009: one live organization membership per provider and service. A
// second organization asking for a provider who is already a live member
// elsewhere, or whom the owning service reports as managed by another
// organization, is refused with the same stable code every time, and the
// second organization is left with no live membership.
func TestSection66_PROV009_ConflictingMembershipIsRefusedDeterministically(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	owning := newFakeOwningService(t, platformclients.CategoryDispatch, platformclients.DispatchManagedProviderBase)
	shared := "prv_s66_shared_" + randomHex()[:8]
	owning.providers[shared] = &fakeOwningProvider{email: "eze.s66@example.test", phone: "+2348035550009",
		accountState: orgprovider.AccountActive, version: 1}
	orgA := createOrganization(t, pool, "S66 Policy A", "RC-S66-PA-"+randomHex()[:6])
	orgB := createOrganization(t, pool, "S66 Policy B", "RC-S66-PB-"+randomHex()[:6])
	seedEligibleOrganization(t, pool, orgA.ID)
	seedEligibleOrganization(t, pool, orgB.ID)
	service := section66ProviderService(pool, section66DispatchClient(owning), platformclients.CategoryDispatch, newSection66Wallet(), &authclients.FakeSender{})
	create := func(org string) error {
		_, err := service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: section66Actor(org),
			LegalName: "Eze Nna", Email: "eze.s66@example.test", Phone: "+2348035550009", ServiceCategory: platformclients.CategoryDispatch,
			RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov009-" + randomHex()})
		return err
	}
	if err := create(orgA.ID); err != nil {
		t.Fatalf("first organization: %v", err)
	}
	for attempt := 0; attempt < 2; attempt++ {
		err := create(orgB.ID)
		if appStatus(err) != http.StatusConflict || appCode(err) != string(errorcodes.ProviderAlreadyManaged) {
			t.Fatalf("attempt %d from a second organization = %v, want 409 %s", attempt, err, errorcodes.ProviderAlreadyManaged)
		}
	}
	// The owning service itself reports the provider as managed by A.
	owning.mu.Lock()
	owning.providers[shared].org = orgA.ID
	owning.mu.Unlock()
	if err := create(orgB.ID); appCode(err) != string(errorcodes.ProviderAlreadyManaged) {
		t.Fatalf("provider managed by another organization = %v, want %s", err, errorcodes.ProviderAlreadyManaged)
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_organization_provider_memberships
		WHERE organization_id=$1 AND status NOT IN ('CANCELLED')`, orgB.ID); n != 0 {
		t.Fatalf("second organization holds %d live memberships, want 0", n)
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_organization_provider_memberships
		WHERE provider_id=$1 AND status NOT IN ('CANCELLED','DECLINED','EXPIRED','REMOVED')`, shared); n != 1 {
		t.Fatalf("live memberships for the provider = %d, want 1", n)
	}
}

// PROV-007: the sub-wallet request times out after Wallet created the
// account. The membership stays pending (not ACTIVE), the link is marked for
// reconciliation, and reconciliation re-asks under the SAME idempotency key,
// so exactly one wallet exists and the membership then activates.
func TestSection66_PROV007_SubWalletTimeoutReconcilesToExactlyOneWallet(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	owning := newFakeOwningService(t, platformclients.CategoryDispatch, platformclients.DispatchManagedProviderBase)
	organization := createOrganization(t, pool, "S66 Wallet Timeout Co", "RC-S66-W-"+randomHex()[:6])
	seedEligibleOrganization(t, pool, organization.ID)
	home := seedBranch(t, pool, organization.ID, "S66 Home "+randomHex()[:4])
	wallet := newSection66Wallet()
	wallet.loseFirstSubWallet = true
	service := section66ProviderService(pool, section66DispatchClient(owning), platformclients.CategoryDispatch, wallet, &authclients.FakeSender{})
	actor := section66Actor(organization.ID)

	result, err := service.CreateProvider(ctx, providerusecases.CreateProviderInput{Tenant: actor, LegalName: "Dayo Ola",
		Email: "dayo.s66@example.test", Phone: "+2348035550004", ServiceCategory: platformclients.CategoryDispatch,
		RelationshipType: "EMPLOYEE", IdempotencyKey: "s66-prov007-" + randomHex()})
	if err != nil {
		t.Fatal(err)
	}
	membershipID, providerID := result.Membership.ID, *result.Membership.ProviderID
	owning.verify(providerID)
	owning.decide(t, providerID, true)
	if _, err := service.UpdateMembership(ctx, providerusecases.UpdateMembershipInput{Tenant: actor, MembershipID: membershipID, HomeBranchID: &home}); err != nil {
		t.Fatal(err)
	}
	if _, err := service.SyncAssociation(ctx, organization.ID, membershipID); err != nil {
		t.Fatal(err)
	}

	var status, linkStatus string
	read := func() {
		t.Helper()
		if err := pool.QueryRow(ctx, `SELECT m.status, l.status FROM fleet_partner_organization_provider_memberships m
			JOIN fleet_partner_provider_subwallet_links l ON l.provider_membership_id = m.id WHERE m.id=$1`, membershipID).Scan(&status, &linkStatus); err != nil {
			t.Fatal(err)
		}
	}
	read()
	if status != providermodels.StatusPendingSetup || linkStatus != providermodels.SubWalletReconciliationRequired {
		t.Fatalf("after a lost sub-wallet response: membership=%s link=%s, want PENDING_SETUP/%s",
			status, linkStatus, providermodels.SubWalletReconciliationRequired)
	}

	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_provider_provisioning_sagas SET next_attempt_at=now() WHERE membership_id=$1`, membershipID); err != nil {
		t.Fatal(err)
	}
	if _, err := service.Reconcile(ctx, 50); err != nil {
		t.Fatal(err)
	}
	read()
	if status != providermodels.StatusActive || linkStatus != providermodels.SubWalletActive {
		t.Fatalf("after reconciliation: membership=%s link=%s, want ACTIVE/ACTIVE", status, linkStatus)
	}
	wallet.mu.Lock()
	accounts, calls := len(wallet.accounts), append([]string(nil), wallet.ensureCalls...)
	wallet.mu.Unlock()
	if accounts != 1 || len(calls) != 2 || calls[0] != calls[1] {
		t.Fatalf("wallet accounts=%d ensure calls=%v; want one account requested twice under one key", accounts, calls)
	}
	var accountID string
	if err := pool.QueryRow(ctx, `SELECT wallet_account_id FROM fleet_partner_provider_subwallet_links WHERE provider_membership_id=$1`, membershipID).Scan(&accountID); err != nil {
		t.Fatal(err)
	}
	if accountID != wallet.accounts[calls[0]] {
		t.Fatalf("linked account %s, want the single wallet %s", accountID, wallet.accounts[calls[0]])
	}
}

// section66ActiveMembership seeds an ACTIVE managed provider with a linked
// sub-wallet (account fear_s66_<membership>).
func section66ActiveMembership(t *testing.T, pool *pgxpool.Pool, organizationID string) *providermodels.Membership {
	t.Helper()
	providerID := "prv_s66_" + randomHex()[:10]
	membership := &providermodels.Membership{ProviderService: "driver-dispatch-delivery-service",
		ServiceCategory: providermodels.CategoryDispatch, OnboardingSource: providermodels.SourceSponsored,
		RelationshipType: providermodels.RelationshipEmployee, Status: providermodels.StatusActive, ProviderID: &providerID}
	if err := providerrepos.NewRepository(pool).CreateMembership(context.Background(), pool, organizationID, membership); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(context.Background(), `INSERT INTO fleet_partner_provider_subwallet_links
		(provider_membership_id, organization_id, wallet_account_id, provider_id, provider_service, currency, status,
		 freshness_state, source_version, synced_at)
		VALUES ($1, $2, $3, $4, 'DISPATCH', 'NGN', 'ACTIVE', 'CURRENT', 1, now())`,
		membership.ID, organizationID, "fear_s66_"+membership.ID, providerID); err != nil {
		t.Fatal(err)
	}
	return membership
}

func section66MembershipStatus(t *testing.T, pool *pgxpool.Pool, id string) string {
	t.Helper()
	var status string
	if err := pool.QueryRow(context.Background(), `SELECT status FROM fleet_partner_organization_provider_memberships WHERE id=$1`, id).Scan(&status); err != nil {
		t.Fatal(err)
	}
	return status
}

// PROV-008: ending a provider who still holds company work moves them to
// ENDING (no new work), never straight to REMOVED; the assignment is left
// in place, a repeated end is refused, the worker waits, and removal
// completes only once that work has finished.
func TestSection66_PROV008_OffboardingWithActiveWorkEndsSafely(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	organization := createOrganization(t, pool, "S66 Offboard Co", "RC-S66-O-"+randomHex()[:6])
	membership := section66ActiveMembership(t, pool, organization.ID)
	wallet := newSection66Wallet()
	zero := int64(0)
	wallet.available, wallet.pending = &zero, &zero
	service := providerusecases.NewService(providerusecases.Options{Pool: pool, Providers: providerrepos.NewRepository(pool),
		Organizations: activeOrgReader{}, Contracts: platformclients.ContractSet{Wallet: wallet},
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool))})
	projection := seedProjection(t, pool, organization.ID, "req-s66-offboard-"+randomHex()[:6], mktmodels.ProjectionAssignmentPending)
	assignment := seedAssignment(t, pool, organization.ID, projection.ID, membership, time.Now().Add(time.Hour))
	actor := section66Actor(organization.ID)

	if err := service.Remove(ctx, actor, membership.ID, "contract_ended", 0); err != nil {
		t.Fatalf("end membership with live work: %v", err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusEnding {
		t.Fatalf("status = %s, want ENDING", status)
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_provider_assignments WHERE id=$1 AND status=$2`,
		assignment.ID, mktmodels.AssignmentPendingProviderResponse); n != 1 {
		t.Fatal("the live assignment was deleted or altered by offboarding")
	}
	if err := service.Remove(ctx, actor, membership.ID, "contract_ended", 0); appCode(err) != string(errorcodes.ProviderHasConflictingWork) {
		t.Fatalf("repeated end with live work = %v, want %s", err, errorcodes.ProviderHasConflictingWork)
	}
	if _, err := service.RunMembershipLifecycle(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusEnding {
		t.Fatalf("worker removed a provider with live work: %s", status)
	}

	// The work finishes; the worker completes the removal.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_provider_assignments SET status=$2 WHERE id=$1`, assignment.ID, mktmodels.AssignmentCompleted); err != nil {
		t.Fatal(err)
	}
	if _, err := service.RunMembershipLifecycle(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusRemoved {
		t.Fatalf("after the work finished: %s, want REMOVED", status)
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_provider_membership_history WHERE membership_id=$1 AND to_status IN ('ENDING','REMOVED')`, membership.ID); n != 2 {
		t.Fatalf("history ENDING/REMOVED rows = %d, want 2", n)
	}
}

// WAL-007: ending a membership while the provider sub-wallet still holds a
// balance (or has money in flight, or cannot be read) is governed by the
// offboarding settlement policy: the membership stops at ENDING, a final
// removal is refused with the stable provider_wallet_balance_unsettled code,
// no wallet command is issued and nothing financial is deleted. Once the
// balance is settled the removal completes.
func TestSection66_WAL007_OffboardingWithUnsettledBalanceIsHeldAndLedgerPreserved(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	organization := createOrganization(t, pool, "S66 Balance Co", "RC-S66-B-"+randomHex()[:6])
	membership := section66ActiveMembership(t, pool, organization.ID)
	wallet := newSection66Wallet()
	remaining, zero := int64(12_500), int64(0)
	wallet.available, wallet.pending = &remaining, &zero
	service := providerusecases.NewService(providerusecases.Options{Pool: pool, Providers: providerrepos.NewRepository(pool),
		Organizations: activeOrgReader{}, Contracts: platformclients.ContractSet{Wallet: wallet},
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool))})
	actor := section66Actor(organization.ID)

	// An earlier allocation is part of the provider's money history.
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_provider_allocation_instructions
		(id, organization_id, provider_membership_id, provider_id, provider_subwallet_id, organization_wallet_id,
		 allocation_type, amount_minor, currency, business_reference_type, business_reference_id, reason_code,
		 requested_by, idempotency_key, request_fingerprint, status, created_by)
		VALUES ($1, $2, $3, $4, $5, 'fwal_s66', 'SALARY', 12500, 'NGN', 'PAYROLL_REFERENCE', 'payroll-s66', 'MONTHLY_SALARY',
		        'oru_s66', $6, 'fp', 'COMPLETED', 'oru_s66')`,
		"fpal_s66_"+randomHex()[:8], organization.ID, membership.ID, *membership.ProviderID, "fear_s66_"+membership.ID, "s66-wal007-"+randomHex()); err != nil {
		t.Fatal(err)
	}

	if err := service.Remove(ctx, actor, membership.ID, "contract_ended", 0); err != nil {
		t.Fatalf("end membership: %v", err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusEnding {
		t.Fatalf("with a remaining balance: %s, want ENDING", status)
	}
	err := service.Remove(ctx, actor, membership.ID, "contract_ended", 0)
	if appStatus(err) != http.StatusConflict || appCode(err) != string(errorcodes.ProviderWalletBalanceUnsettled) {
		t.Fatalf("final removal with a balance = %v, want 409 %s", err, errorcodes.ProviderWalletBalanceUnsettled)
	}
	if _, err := service.RunMembershipLifecycle(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusEnding {
		t.Fatalf("worker removed a provider with a balance: %s", status)
	}

	// A pending balance and an unreadable wallet hold it the same way.
	wallet.mu.Lock()
	pending := int64(300)
	wallet.available, wallet.pending = &zero, &pending
	wallet.mu.Unlock()
	if err := service.OffboardingBalanceBlock(ctx, organization.ID, membership.ID); appCode(err) != string(errorcodes.ProviderWalletBalanceUnsettled) {
		t.Fatalf("pending balance = %v", err)
	}
	wallet.mu.Lock()
	wallet.pending, wallet.readErr = &zero, &platformclients.Error{Service: "payment-wallet-service", Outcome: platformclients.OutcomeTransient}
	wallet.mu.Unlock()
	if err := service.OffboardingBalanceBlock(ctx, organization.ID, membership.ID); appCode(err) != string(errorcodes.ProviderWalletBalanceUnsettled) {
		t.Fatalf("unreadable balance = %v (unknown must never read as empty)", err)
	}
	// Money still moving (an open withdrawal) holds it too.
	wallet.mu.Lock()
	wallet.readErr = nil
	wallet.mu.Unlock()
	withdrawal := "fpwd_s66_" + randomHex()[:8]
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_provider_withdrawal_requests
		(id, organization_id, provider_membership_id, provider_id, provider_subwallet_id, amount_minor, currency,
		 destination_reference, policy_mode, requested_by_actor_type, requested_by, idempotency_key, request_fingerprint, status)
		VALUES ($1, $2, $3, $4, $5, 100, 'NGN', 'bank_ref', 'PROVIDER_DIRECT', 'PROVIDER', $4, $6, 'fp', 'PROCESSING')`,
		withdrawal, organization.ID, membership.ID, *membership.ProviderID, "fear_s66_"+membership.ID, "s66-wd-"+randomHex()); err != nil {
		t.Fatal(err)
	}
	if err := service.OffboardingBalanceBlock(ctx, organization.ID, membership.ID); appCode(err) != string(errorcodes.ProviderWalletBalanceUnsettled) {
		t.Fatalf("open withdrawal = %v", err)
	}
	if wallet.mutationCount() != 0 {
		t.Fatalf("offboarding issued %d wallet commands, want 0", wallet.mutationCount())
	}

	// Settled: the withdrawal completed and the sub-wallet reads empty.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_provider_withdrawal_requests SET status='COMPLETED' WHERE id=$1`, withdrawal); err != nil {
		t.Fatal(err)
	}
	if err := service.Remove(ctx, actor, membership.ID, "contract_ended", 0); err != nil {
		t.Fatalf("removal once settled: %v", err)
	}
	if status := section66MembershipStatus(t, pool, membership.ID); status != providermodels.StatusRemoved {
		t.Fatalf("after settlement: %s, want REMOVED", status)
	}
	// The financial record survives offboarding untouched.
	for name, query := range map[string]string{
		"allocations": `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE provider_membership_id=$1`,
		"withdrawals": `SELECT count(*) FROM fleet_partner_provider_withdrawal_requests WHERE provider_membership_id=$1`,
		"sub-wallet":  `SELECT count(*) FROM fleet_partner_provider_subwallet_links WHERE provider_membership_id=$1`,
	} {
		if n := section66Count(t, pool, query, membership.ID); n != 1 {
			t.Fatalf("%s rows after offboarding = %d, want 1 (preserved)", name, n)
		}
	}
	if wallet.mutationCount() != 0 {
		t.Fatalf("offboarding issued %d wallet commands, want 0", wallet.mutationCount())
	}
}

// WAL-001 (and the version gate of BC-003): a marketplace settlement event
// from payment-wallet-service updates the company's finance projection once.
// A redelivery is a duplicate, concurrent deliveries project once, and an
// event from a newer schema version is refused without projecting.
func TestSection66_WAL001_SettlementEventProjectsOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	organization := createOrganization(t, pool, "S66 Settlement Co", "RC-S66-E-"+randomHex()[:6])
	service := financeusecases.NewService(financerepos.NewRepository(pool), nil, events.NewDomainPublisher(events.NewOutboxRepository(pool)))
	reference := "stl_s66_" + randomHex()[:8]
	event := events.Envelope{EventID: "evt-s66-" + randomHex(), EventType: "wallet.settlement.completed.v1", SchemaVersion: 1,
		AggregateType: "SETTLEMENT", AggregateID: reference, AggregateVersion: 1, OrganizationID: organization.ID,
		CorrelationID: "cor-s66", OccurredAt: time.Now(), Producer: "payment-wallet-service",
		Payload: json.RawMessage(`{"jobReference":"job-s66-1","status":"SETTLED","amountMinor":150000,"currency":"NGN"}`)}
	raw, _ := json.Marshal(event)

	var wg sync.WaitGroup
	outcomes := make(chan string, 4)
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			status, err := service.IngestWalletEvent(ctx, raw)
			if err == nil {
				outcomes <- status
			}
		}()
	}
	wg.Wait()
	close(outcomes)
	processed := 0
	for status := range outcomes {
		if status == "PROCESSED" {
			processed++
		}
	}
	if processed != 1 {
		t.Fatalf("concurrent deliveries processed %d times, want 1", processed)
	}
	if status, err := service.IngestWalletEvent(ctx, raw); err != nil || status != "DUPLICATE" {
		t.Fatalf("redelivery = %s %v, want DUPLICATE", status, err)
	}
	var rows int
	var amount, version int64
	if err := pool.QueryRow(ctx, `SELECT count(*), COALESCE(max(amount_minor),0), COALESCE(max(source_version),0)
		FROM fleet_partner_finance_projections WHERE organization_id=$1 AND projection_type='SETTLEMENT' AND wallet_reference=$2`,
		organization.ID, reference).Scan(&rows, &amount, &version); err != nil {
		t.Fatal(err)
	}
	if rows != 1 || amount != 150000 || version != 1 {
		t.Fatalf("settlement projection rows=%d amount=%d version=%d, want 1/150000/1", rows, amount, version)
	}

	// A future schema version is not guessed at.
	future := event
	future.EventID, future.AggregateID, future.SchemaVersion = "evt-s66-future-"+randomHex(), "stl_s66_future_"+randomHex()[:6], 99
	futureRaw, _ := json.Marshal(future)
	if _, err := service.IngestWalletEvent(ctx, futureRaw); err == nil {
		t.Fatal("an unsupported future schema version was accepted")
	}
	if n := section66Count(t, pool, `SELECT count(*) FROM fleet_partner_finance_projections WHERE organization_id=$1 AND wallet_reference=$2`,
		organization.ID, future.AggregateID); n != 0 {
		t.Fatalf("future-version event projected %d rows, want 0", n)
	}
}

// WAL-002: completed company work credits nothing to the provider. A job
// settlement reaching the company projects only on the company side; no
// allocation instruction exists and no wallet operation is sent, so the
// provider sub-wallet is unchanged until the company allocates.
func TestSection66_WAL002_CompletedWorkDoesNotCreditTheProviderSubWallet(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	var subWalletVersion int64
	if err := f.pool.QueryRow(ctx, `SELECT source_version FROM fleet_partner_provider_subwallet_links WHERE provider_membership_id=$1`, f.membership).Scan(&subWalletVersion); err != nil {
		t.Fatal(err)
	}
	finance := financeusecases.NewService(financerepos.NewRepository(f.pool), nil, events.NewDomainPublisher(events.NewOutboxRepository(f.pool)))
	event := events.Envelope{EventID: "evt-s66-w2-" + randomHex(), EventType: "wallet.settlement.completed.v1", SchemaVersion: 1,
		AggregateType: "SETTLEMENT", AggregateID: "stl_s66_w2_" + randomHex()[:6], AggregateVersion: 1, OrganizationID: f.organization,
		CorrelationID: "cor-s66", OccurredAt: time.Now(), Producer: "payment-wallet-service",
		Payload: json.RawMessage(`{"jobReference":"job-s66-company-op","providerId":"prv_external_1","status":"SETTLED","amountMinor":90000,"currency":"NGN"}`)}
	raw, _ := json.Marshal(event)
	if status, err := finance.IngestWalletEvent(ctx, raw); err != nil || status != "PROCESSED" {
		t.Fatalf("settlement ingestion = %s %v", status, err)
	}
	if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
		t.Fatal(err)
	}
	if n := section66Count(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE provider_membership_id=$1`, f.membership); n != 0 {
		t.Fatalf("completed work created %d provider allocations, want 0", n)
	}
	if len(f.wallet.submits) != 0 {
		t.Fatalf("completed work sent %d wallet operations, want 0", len(f.wallet.submits))
	}
	if n := section66Count(t, f.pool, `SELECT count(*) FROM fleet_partner_finance_projections
		WHERE organization_id=$1 AND subject_type='PROVIDER_SUBWALLET'`, f.organization); n != 0 {
		t.Fatalf("completed work projected onto a provider sub-wallet: %d rows", n)
	}
	var after int64
	_ = f.pool.QueryRow(ctx, `SELECT source_version FROM fleet_partner_provider_subwallet_links WHERE provider_membership_id=$1`, f.membership).Scan(&after)
	if after != subWalletVersion {
		t.Fatalf("sub-wallet link moved from version %d to %d", subWalletVersion, after)
	}

	// Only a company allocation moves money to the provider.
	if _, err := f.service.RequestAllocation(ctx, salaryAllocation(f, "s66-wal002-"+randomHex())); err != nil {
		t.Fatal(err)
	}
	if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
		t.Fatal(err)
	}
	if len(f.wallet.submits) != 1 {
		t.Fatalf("after an allocation, wallet operations = %d, want 1", len(f.wallet.submits))
	}
}

// WAL-003: the same allocation sent twice under one idempotency key is one
// instruction and, across repeated worker passes, one wallet operation.
func TestSection66_WAL003_RepeatedAllocationIsOneWalletOperation(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	key := "s66-wal003-" + randomHex()
	first, err := f.service.RequestAllocation(ctx, salaryAllocation(f, key))
	if err != nil {
		t.Fatal(err)
	}
	second, err := f.service.RequestAllocation(ctx, salaryAllocation(f, key))
	if err != nil || second.ID != first.ID {
		t.Fatalf("repeat = %s %v, want the original %s", second.ID, err, first.ID)
	}
	for i := 0; i < 3; i++ {
		if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
			t.Fatal(err)
		}
	}
	if len(f.wallet.submits) != 1 {
		t.Fatalf("wallet operations = %d, want 1", len(f.wallet.submits))
	}
	if n := section66Count(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE organization_id=$1`, f.organization); n != 1 {
		t.Fatalf("allocation instructions = %d, want 1", n)
	}
}

// WAL-005: an allocation whose currency does not match the provider
// sub-wallet, or a sub-wallet whose currency does not match the company
// wallet, is rejected before any wallet command and records nothing.
func TestSection66_WAL005_CurrencyMismatchIsRejectedBeforeAnyWalletCommand(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	usd := salaryAllocation(f, "s66-wal005-usd-"+randomHex())
	usd.Currency = "USD"
	if _, err := f.service.RequestAllocation(ctx, usd); err == nil {
		t.Fatal("a USD allocation into an NGN sub-wallet was accepted")
	}
	// The provider sub-wallet in another currency than the company wallet.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_subwallet_links SET currency='USD' WHERE provider_membership_id=$1`, f.membership); err != nil {
		t.Fatal(err)
	}
	if _, err := f.service.RequestAllocation(ctx, salaryAllocation(f, "s66-wal005-ngn-"+randomHex())); err == nil {
		t.Fatal("an allocation between an NGN company wallet and a USD sub-wallet was accepted")
	}
	if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
		t.Fatal(err)
	}
	if len(f.wallet.submits) != 0 {
		t.Fatalf("a mismatched allocation reached the wallet %d times", len(f.wallet.submits))
	}
	if n := section66Count(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE organization_id=$1`, f.organization); n != 0 {
		t.Fatalf("mismatched allocations recorded %d instructions, want 0", n)
	}
}

// WAL-006: a provider reaches only their own sub-wallet. There is no
// provider route to the company wallet, and the provider's own sub-wallet
// view never carries the company wallet account.
func TestSection66_WAL006_ProviderCannotReachTheCompanyWallet(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	providerID := "prv_s66_self_" + randomHex()
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organization_provider_memberships SET provider_id=$2 WHERE id=$1`, f.membership, providerID); err != nil {
		t.Fatal(err)
	}
	providerSvc := providerusecases.NewService(providerusecases.Options{Pool: f.pool, Providers: providerrepos.NewRepository(f.pool), Organizations: activeOrgReader{}})
	router := selfServiceRouter(t, &app.Components{Providers: providerSvc, CompanyWallet: f.service})
	dispatch := "driver-dispatch-delivery-service"
	base := "/providers/" + providerID

	for _, path := range []string{"/wallet", "/wallet/transactions", base + "/wallet", base + "/company-wallet", base + "/sub-wallet/allocations"} {
		code, _, raw := selfCall(t, router, dispatch, http.MethodGet, path, nil, nil)
		if code != http.StatusNotFound && code != http.StatusForbidden {
			t.Fatalf("provider GET %s = %d %s, want denied", path, code, raw)
		}
		if strings.Contains(raw, "fwal_org_1") {
			t.Fatalf("provider GET %s leaked the company wallet: %s", path, raw)
		}
	}
	code, body, raw := selfCall(t, router, dispatch, http.MethodGet, base+"/sub-wallet", nil, nil)
	if code != http.StatusOK || body["data"].(map[string]any)["membershipId"] != f.membership {
		t.Fatalf("own sub-wallet = %d %s", code, raw)
	}
	if strings.Contains(raw, "fwal_org_1") {
		t.Fatalf("own sub-wallet view leaked the company wallet: %s", raw)
	}
}
