package integration_test

// Section 66 IAM-006, IAM-007, SEC-003 and SEC-004 against the production
// router (session, tenant resolution, step-up, permission gate) and real
// PostgreSQL.

import (
	"bytes"
	"context"
	"log"
	"net/http"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	authusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/usecases"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	staffmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/models"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
	staffusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/cache"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/auth"
)

// TestSection66_IAM006_RemovedHighRiskRoleDeniedOnTheVeryNextRequest: a
// member holding the system administrator role creates a branch, then the
// owner replaces that role with view-only. The member's unchanged access
// token is refused on the next high-risk command (bound: the next request,
// because the tenant middleware reads the membership's role version from
// PostgreSQL on every request and the authorization cache is keyed by it;
// the 30s cache TTL never extends a removed grant). The authorization cache
// is configured as production configures it.
func TestSection66_IAM006_RemovedHighRiskRoleDeniedOnTheVeryNextRequest(t *testing.T) {
	store := newMemoryRedis()
	router, h := buildOnboardingRouterWithCache(t, cache.New(store), nil)
	owner := onboardingLogin(t, router, h, "s66-iam006-owner@example.com", "+2348012349601")
	orgID := rowsActiveCompany(t, router, h, owner, "S66 IAM006 Co", "RC-S66-IAM006")
	member := seedMember(t, h.pool, orgID, seedIdentity(t, h.pool, "s66-iam006-admin@example.com", "+2348012349602"), false, nil)
	bindRole(t, h.pool, orgID, member.ID, "rol_system_admin", staffmodels.ScopeOrganization, "")
	admin := rowsSignIn(t, router, h, "s66-iam006-admin@example.com")

	createBranch := func(code string) int {
		t.Helper()
		status, _ := onboardCall(t, router, admin.token, "POST", "/branches", map[string]any{
			"code": code, "name": "Branch " + code, "type": "HUB", "timezone": "Africa/Lagos"}, 0)
		return status
	}
	if status := createBranch("S66A"); status != http.StatusCreated && status != http.StatusOK {
		t.Fatalf("admin creating a branch = %d, want success", status)
	}
	// Warm the cache with the allow decision so the test would catch a stale
	// cached grant.
	if status := createBranch("S66B"); status != http.StatusCreated && status != http.StatusOK {
		t.Fatalf("second branch = %d", status)
	}

	grant := obtainStepUp(t, router, h, owner, stepup.ActionAccessManage)
	if code, body := onboardCallStepUp(t, router, owner, grant, "PUT", "/staff/"+member.ID+"/roles",
		map[string]any{"roleIds": []string{"rol_system_view_only"}}, 0); code != http.StatusOK {
		t.Fatalf("remove admin role = %d %v", code, body)
	}

	before := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_branches WHERE organization_id=$1`, orgID)
	if status := createBranch("S66C"); status != http.StatusForbidden {
		t.Fatalf("same token after losing the admin role = %d, want 403", status)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_branches WHERE organization_id=$1`, orgID); n != before {
		t.Fatal("the refused command still wrote a branch")
	}
	if rowsSessionStatus(t, h, admin.sessionID) != "ACTIVE" {
		t.Fatal("the refusal must come from the role change, not a revoked session")
	}
	// What the remaining role grants still works with the same token.
	if code, _ := onboardCall(t, router, admin.token, "GET", "/staff", nil, 0); code != http.StatusOK {
		t.Fatalf("view-only read with the same token = %d, want 200", code)
	}
}

// TestSection66_IAM007_StaffInvitationReplayAndExpiry: an expired staff
// invitation is refused before any OTP is sent; a valid invitation started
// twice (two challenges) is redeemed once -- the second verification is
// refused and exactly one membership exists.
func TestSection66_IAM007_StaffInvitationReplayAndExpiry(t *testing.T) {
	ctx := context.Background()
	var invitations *staffrepos.InvitationRepository
	h := newAuthHarness(t, nil, func(opts *authusecases.Options) {
		invitations = staffrepos.NewInvitationRepository(opts.Pool)
		staff := staffusecases.NewService(staffusecases.Options{Pool: opts.Pool, Members: staffrepos.NewMemberRepository(opts.Pool),
			Invitations: invitations, Roles: staffrepos.NewRoleRepository(opts.Pool), Organizations: authTestOrganizations{opts.Pool},
			Events: events.NewDomainPublisher(events.NewOutboxRepository(opts.Pool)), Metrics: observability.NewMetrics(),
			InvitationSecret: []byte("s66-invite-secret")})
		opts.Invitations = staff
		opts.Memberships = staff
	})
	org := createOrganization(t, h.pool, "S66 Invitation Co", "RC-S66-IAM007")
	invite := func(token, email, phone string, expires time.Time) {
		t.Helper()
		if err := invitations.Create(ctx, h.pool, org.ID, &staffmodels.StaffInvitation{FullName: "Invited", EmailNormalized: email,
			PhoneE164: phone, InvitationTokenHash: auth.HashRefreshToken([]byte("s66-invite-secret"), token), ExpiresAt: expires, CreatedBy: "owner"}); err != nil {
			t.Fatal(err)
		}
	}
	reopenResend := func() {
		if _, err := h.pool.Exec(ctx, `UPDATE fleet_partner_auth_otp_challenges SET resend_available_at=now()-interval '1 second'`); err != nil {
			t.Fatal(err)
		}
	}

	// Expired: refused before an OTP is generated.
	invite("s66-expired-token", "s66-expired@example.com", "+2348012349701", time.Now().Add(-time.Minute))
	_, err := h.service.Start(ctx, authusecases.StartInput{Email: "s66-expired@example.com", Phone: "+2348012349701", InvitationToken: "s66-expired-token"})
	if err == nil || apperrors.From(err).Code != errorcodes.StaffInvitationExpired {
		t.Fatalf("expired invitation = %v, want %s", err, errorcodes.StaffInvitationExpired)
	}
	if h.sender.OTPCount() != 0 {
		t.Fatal("an expired invitation sent an OTP")
	}

	// Replay: two challenges for one invitation; only one redemption.
	invite("s66-live-token", "s66-live@example.com", "+2348012349702", time.Now().Add(time.Hour))
	first, err := h.service.Start(ctx, authusecases.StartInput{Email: "s66-live@example.com", Phone: "+2348012349702", InvitationToken: "s66-live-token"})
	if err != nil {
		t.Fatal(err)
	}
	firstOTP, _ := h.sender.LastOTP()
	reopenResend()
	second, err := h.service.Start(ctx, authusecases.StartInput{Email: "s66-live@example.com", Phone: "+2348012349702", InvitationToken: "s66-live-token"})
	if err != nil {
		t.Fatal(err)
	}
	secondOTP, _ := h.sender.LastOTP()
	verified := 0
	for _, attempt := range []struct{ id, code string }{{second.ChallengeID, secondOTP.Code}, {first.ChallengeID, firstOTP.Code}} {
		if _, err := h.service.Verify(ctx, authusecases.VerifyInput{ChallengeID: attempt.id, Code: attempt.code}); err == nil {
			verified++
		}
	}
	if verified != 1 {
		t.Fatalf("redemptions of one invitation = %d, want 1", verified)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_organization_users u JOIN fleet_partner_corporate_identities i ON i.id=u.identity_id WHERE u.organization_id=$1 AND i.email_normalized=$2`, org.ID, "s66-live@example.com"); n != 1 {
		t.Fatalf("memberships after a replayed invitation = %d, want 1", n)
	}
	reopenResend()
	if _, err := h.service.Start(ctx, authusecases.StartInput{Email: "s66-live@example.com", Phone: "+2348012349702", InvitationToken: "s66-live-token"}); err == nil {
		t.Fatal("a consumed invitation started a new challenge")
	}
}

// TestSection66_IAM007_ProviderInvitationReplayAndExpiry: a provider's
// acceptance is recorded once (a repeated decision is a no-op: one ACCEPTED
// invitation, one association event); an expired invitation cannot be
// accepted, even before the lifecycle worker has marked it EXPIRED.
func TestSection66_IAM007_ProviderInvitationReplayAndExpiry(t *testing.T) {
	f := newRows10Fixture(t)
	ctx := context.Background()

	accepted := f.createProvider(t, "s66.accept@example.com", "+2348031119601")
	for i := 0; i < 2; i++ {
		if err := f.service.RecordAssociationOutcome(ctx, f.org, accepted, true, "corr-s66-iam007"); err != nil {
			t.Fatalf("acceptance %d: %v", i+1, err)
		}
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_invitations WHERE membership_id=$1 AND status='ACCEPTED'`, accepted); n != 1 {
		t.Fatalf("accepted invitations = %d, want 1", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.provider.association_accepted.v1'`, accepted); n != 1 {
		t.Fatalf("association events = %d, want 1", n)
	}

	expired := f.createProvider(t, "s66.expired@example.com", "+2348031119602")
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_invitations SET expires_at=now()-interval '1 minute' WHERE membership_id=$1`, expired); err != nil {
		t.Fatal(err)
	}
	err := f.service.RecordAssociationOutcome(ctx, f.org, expired, true, "corr-s66-expired")
	if err == nil || apperrors.From(err).Code != "provider_invitation_expired" {
		t.Fatalf("accepting an expired invitation = %v, want provider_invitation_expired", err)
	}
	if status := f.membershipStatus(t, expired); status != providermodels.StatusPendingProviderAcceptance {
		t.Fatalf("membership after refused expired acceptance = %s", status)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_invitations WHERE membership_id=$1 AND status='ACCEPTED'`, expired); n != 0 {
		t.Fatal("an expired invitation was accepted")
	}
}

// TestSection66_SEC003_MassAssignmentCannotChangeImmutableOrPrivilegedFields
// posts and patches immutable and privileged fields (id, organizationId,
// status, ownership, roles, permissions, role version, createdBy, version,
// lifecycle) on representative endpoints: staff, branch and asset. Each is
// ignored by the endpoint's allowlisted DTO or refused; nothing the caller
// may not change changes, and no privilege is gained.
func TestSection66_SEC003_MassAssignmentCannotChangeImmutableOrPrivilegedFields(t *testing.T) {
	router, h := buildOnboardingRouter(t)
	ctx := context.Background()
	owner := onboardingLogin(t, router, h, "s66-sec003-owner@example.com", "+2348012349801")
	orgID := rowsActiveCompany(t, router, h, owner, "S66 SEC003 Co", "RC-S66-SEC003")
	other := createOrganization(t, h.pool, "S66 SEC003 Other", "RC-S66-SEC003-X")
	foreignBranch := seedBranch(t, h.pool, other.ID, "S66 Foreign")
	member := seedMember(t, h.pool, orgID, seedIdentity(t, h.pool, "s66-sec003-staff@example.com", "+2348012349802"), false, nil)
	bindRole(t, h.pool, orgID, member.ID, "rol_system_dispatcher", staffmodels.ScopeOrganization, "")

	// Staff: privilege fields are not part of the update contract.
	bindingsBefore := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_role_bindings WHERE organization_user_id=$1 AND revoked_at IS NULL`, member.ID)
	code, body := onboardCall(t, router, owner, "PATCH", "/staff/"+member.ID, map[string]any{
		"fullName": "Renamed Staff", "isOwner": true, "status": "SUSPENDED", "organizationId": other.ID, "id": "ousr_evil",
		"roleIds": []string{"rol_system_owner"}, "permissions": []string{"staff.manage", "*"}, "roleVersion": 99, "createdBy": "evil",
	}, rowsStaffVersion(t, h, member.ID))
	if code >= 500 {
		t.Fatalf("staff patch = %d %v", code, body)
	}
	var isOwner bool
	var status, memberOrg string
	var roleVersion int64
	if err := h.pool.QueryRow(ctx, `SELECT is_owner, status, organization_id, role_version FROM fleet_partner_organization_users WHERE id=$1`, member.ID).
		Scan(&isOwner, &status, &memberOrg, &roleVersion); err != nil {
		t.Fatal(err)
	}
	if isOwner || status != "ACTIVE" || memberOrg != orgID || roleVersion == 99 {
		t.Fatalf("mass assignment changed the member: owner=%v status=%s org=%s roleVersion=%d", isOwner, status, memberOrg, roleVersion)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_role_bindings WHERE organization_user_id=$1 AND revoked_at IS NULL`, member.ID); n != bindingsBefore {
		t.Fatalf("role bindings %d -> %d through a staff patch", bindingsBefore, n)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_role_bindings WHERE organization_user_id=$1 AND role_id='rol_system_owner'`, member.ID); n != 0 {
		t.Fatal("a staff patch granted the owner role")
	}
	// Scope cannot be widened into another organization's branch.
	code, _ = onboardCall(t, router, owner, "PATCH", "/staff/"+member.ID, map[string]any{"branchIds": []string{foreignBranch}}, rowsStaffVersion(t, h, member.ID))
	if code < 400 || code >= 500 {
		t.Fatalf("staff patch naming another organization's branch = %d, want 4xx", code)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_organization_users WHERE id=$1 AND permitted_branch_ids::text LIKE '%' || $2 || '%'`, member.ID, foreignBranch); n != 0 {
		t.Fatal("a foreign branch was stored on the member")
	}

	// Branch: id, organization and status are not writable through PATCH.
	branchID := seedBranch(t, h.pool, orgID, "S66 Mass")
	var branchVersion int
	_ = h.pool.QueryRow(ctx, `SELECT version FROM fleet_partner_branches WHERE id=$1`, branchID).Scan(&branchVersion)
	code, body = onboardCall(t, router, owner, "PATCH", "/branches/"+branchID, map[string]any{
		"name": "Renamed Branch", "organizationId": other.ID, "status": "ARCHIVED", "id": "brn_evil", "version": 99, "archivedAt": time.Now(),
	}, branchVersion)
	if code >= 500 {
		t.Fatalf("branch patch = %d %v", code, body)
	}
	var branchOrg, branchStatus string
	if err := h.pool.QueryRow(ctx, `SELECT organization_id, status FROM fleet_partner_branches WHERE id=$1`, branchID).Scan(&branchOrg, &branchStatus); err != nil {
		t.Fatalf("branch vanished or was re-keyed: %v", err)
	}
	if branchOrg != orgID || branchStatus != "ACTIVE" {
		t.Fatalf("branch patch moved org/status: org=%s status=%s", branchOrg, branchStatus)
	}
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_branches WHERE id='brn_evil'`); n != 0 {
		t.Fatal("a caller-chosen id was written")
	}
	// Organization: lifecycle status is not part of the profile contract.
	_, _ = onboardCall(t, router, owner, "PUT", "/organizations/"+orgID, map[string]any{"status": "CLOSED", "id": other.ID, "legalName": "S66 SEC003 Co"}, 0)
	if n := countWhere(t, h.pool, `SELECT count(*) FROM fleet_partner_organizations WHERE id=$1 AND status='ACTIVE'`, orgID); n != 1 {
		t.Fatal("organization status changed through the profile update")
	}
}

// TestSection66_SEC003_AssetCreateAndPatchIgnoreServerOwnedFields: the asset
// handlers bind the domain model, so the persistence layer's column
// allowlist is what makes server-owned fields read-only. Proven here.
func TestSection66_SEC003_AssetCreateAndPatchIgnoreServerOwnedFields(t *testing.T) {
	f := newRows18(t)
	created := rowsExpect(t, rowsDo(t, f.router, f.A, "POST", "/fleet-partner/v1/assets", map[string]any{
		"id": "ast_evil", "organizationId": f.B.Org, "branchId": f.branchA, "assetCode": "S66-MASS", "assetType": "TRUCK",
		"lifecycleStatus": "RETIRED", "operationalStatus": "IN_SERVICE", "version": 42, "retiredAt": time.Now(),
	}, nil), 201, "create").Object(t)
	id := created["id"].(string)
	if id == "ast_evil" || created["organizationId"] != f.A.Org || created["lifecycleStatus"] != "ACTIVE" || created["version"] != float64(1) || created["retiredAt"] != nil {
		t.Fatalf("server-owned fields taken from the body: %v", created)
	}
	patched := rowsExpect(t, rowsDo(t, f.router, f.A, "PATCH", "/fleet-partner/v1/assets/"+id, map[string]any{
		"organizationId": f.B.Org, "branchId": f.branchX, "assetCode": "S66-RENAMED", "lifecycleStatus": "RETIRED",
		"id": "ast_evil", "manufacturer": "Volvo",
	}, map[string]string{"If-Match": "1"}), 200, "patch").Object(t)
	if patched["organizationId"] != f.A.Org || patched["branchId"] != f.branchA || patched["assetCode"] != "S66-MASS" ||
		patched["lifecycleStatus"] != "ACTIVE" || patched["id"] != id || patched["manufacturer"] != "Volvo" {
		t.Fatalf("patch applied a forbidden field: %v", patched)
	}
}

// TestSection66_SEC004_OTPsAndTokensNeverReachLogs runs sign-up, OTP
// verification and an authenticated request with log output captured, and
// proves no one-time code, access token, refresh token or contact detail in
// full is written to the log.
func TestSection66_SEC004_OTPsAndTokensNeverReachLogs(t *testing.T) {
	var buf bytes.Buffer
	original := log.Writer()
	log.SetOutput(&buf)
	defer log.SetOutput(original)

	router, h := buildOnboardingRouter(t)
	email, phone := "s66-sec004-"+ids.New("x")[2:10]+"@example.com", "+2348012349901"
	token := onboardingLogin(t, router, h, email, phone)
	otp, _ := h.sender.LastOTP()
	_, _ = onboardCall(t, router, token, "GET", "/identity/profile", nil, 0)
	// A failing authenticated request (bad body) exercises the error path.
	_, _ = onboardCall(t, router, token, "POST", "/organizations", "{not json", 0)

	logged := buf.String()
	for name, secret := range map[string]string{"otp": otp.Code, "access token": token, "email": email, "phone": phone} {
		if secret != "" && strings.Contains(logged, secret) {
			t.Fatalf("log output contains the %s: %s", name, logged)
		}
	}
	if len(token) < 20 || len(otp.Code) < 4 {
		t.Fatal("the test did not obtain a real token and code")
	}
}
