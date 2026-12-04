package integration_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	mkthttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/http"
	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	mktrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	orgrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/repositories"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	providerrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// Section 66 assignment traceability (ASN-001 .. ASN-013).
//
// Every provider-facing step goes through the REAL internal routes (HMAC
// service auth, per-route caller allowlist, handler, use case, SQL); every
// corporate step goes through the real tenant handlers or use cases. The only
// stand-in is the Dispatch execution service (s66Execution), which owns the
// canonical reservation and trip.

const (
	s66CallerSecret = "section66-assignment-internal-caller-secret"
	s66DispatchCall = "driver-dispatch-delivery-service"
	s66BackOffice   = "admin-backoffice-service"
)

// s66Execution is a configured Dispatch contract. It reserves, answers
// eligibility, and creates canonical trips idempotently by key. When
// timeoutFirstCreate is set, the first create commits the trip and then
// reports a transport failure, exactly as a timed-out HTTP call would.
type s66Execution struct {
	platformclients.UnimplementedExecution
	mu                 sync.Mutex
	timeoutFirstCreate bool
	reserves           int
	creates            int
	readBacks          int
	createKeys         []string
	readBackKeys       []string
	trips              map[string]string // idempotency key -> trip id
	lastConfirm        platformclients.ConfirmProviderRequest
}

func newS66Execution() *s66Execution {
	return &s66Execution{
		UnimplementedExecution: platformclients.UnimplementedExecution{Category: platformclients.CategoryDispatch},
		trips:                  map[string]string{},
	}
}

func (s *s66Execution) Configured() bool { return true }

func (s *s66Execution) ReserveForOrganization(_ context.Context, _ platformclients.CallMeta,
	request platformclients.ReserveRequest) (platformclients.ReservationOutcome, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.reserves++
	return platformclients.ReservationOutcome{
		ReservationID: "rsv-" + request.SourceRequestID, Status: platformclients.ReservationReserved,
		WinnerOrganizationID: request.OrganizationID, SourceVersion: request.ExpectedSourceVersion + 1,
	}, nil
}

func (s *s66Execution) ValidateProviderEligibility(context.Context, platformclients.CallMeta,
	string, string, string) (platformclients.ProviderEligibility, error) {
	return platformclients.ProviderEligibility{Eligible: true, VehicleOK: true}, nil
}

func (s *s66Execution) ConfirmProviderAndCreateExecution(_ context.Context, _ platformclients.CallMeta,
	request platformclients.ConfirmProviderRequest) (platformclients.ExecutionOutcome, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.creates++
	s.lastConfirm = request
	s.createKeys = append(s.createKeys, request.IdempotencyKey)
	if trip, ok := s.trips[request.IdempotencyKey]; ok {
		return platformclients.ExecutionOutcome{Status: platformclients.ExecutionAlreadyExists, TripID: trip}, nil
	}
	trip := "trip-" + request.FleetAssignmentID
	s.trips[request.IdempotencyKey] = trip
	if s.timeoutFirstCreate && s.creates == 1 {
		// The trip exists at the source; the response was lost.
		return platformclients.ExecutionOutcome{}, context.DeadlineExceeded
	}
	return platformclients.ExecutionOutcome{Status: platformclients.ExecutionCreatedStatus, TripID: trip}, nil
}

func (s *s66Execution) ReadExecutionOutcome(_ context.Context, _ platformclients.CallMeta,
	_ string, idempotencyKey string) (platformclients.ExecutionOutcome, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.readBacks++
	s.readBackKeys = append(s.readBackKeys, idempotencyKey)
	if trip, ok := s.trips[idempotencyKey]; ok {
		return platformclients.ExecutionOutcome{Status: platformclients.ExecutionAlreadyExists, TripID: trip}, nil
	}
	return platformclients.ExecutionOutcome{Status: platformclients.ExecutionRejectedStatus,
		RejectionCode: "execution_not_found"}, nil
}

func (s *s66Execution) snapshot() (creates, readBacks, trips int, createKeys, readBackKeys []string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.creates, s.readBacks, len(s.trips),
		append([]string(nil), s.createKeys...), append([]string(nil), s.readBackKeys...)
}

// s66World is organization A (with dispatcher) and B, the real corporate
// handlers, the real internal provider routes and the stand-in Dispatch.
type s66World struct {
	pool       *pgxpool.Pool
	orgs       rowsOrgs
	dispatcher rowsActor
	service    *mktusecases.Service
	execution  *s66Execution
	corporate  http.Handler
	internal   http.Handler
	modes      mktusecases.OperatingModeReader
}

func newS66World(t *testing.T, label string) *s66World {
	t.Helper()
	orgs := newRowsOrgs(t, label, "rol_system_analyst")
	pool := orgs.pool
	w := &s66World{pool: pool, orgs: orgs, execution: newS66Execution(),
		modes: orgrepos.NewSettingsRepository(pool)}
	w.dispatcher = rowsActor{Org: orgs.A.Org,
		Member: seedApprovalMember(t, pool, orgs.A.Org, "rol_system_dispatcher", "s66-dispatcher")}
	executions := platformclients.ExecutionSet{platformclients.CategoryDispatch: w.execution}
	w.service = mktusecases.NewService(mktusecases.Options{
		Pool:            pool,
		Projections:     mktrepos.NewProjectionRepository(pool),
		Offers:          mktrepos.NewOfferRepository(pool),
		Assignments:     mktrepos.NewAssignmentRepository(pool),
		ExecutionStarts: mktrepos.NewExecutionStartRepository(pool),
		Trips:           mktrepos.NewTripRepository(pool),
		Commands:        mktrepos.NewCommandRepository(pool),
		OperatingModes:  orgrepos.NewSettingsRepository(pool),
		Executions:      executions,
		Eligibility: mktusecases.NewEligibilityChecker(
			app.NewMembershipReader(providerrepos.NewRepository(pool)), executions, nil),
		DurableEligibility: newEligibilityService(pool, healthyAuthority("", "")),
		Events:             events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		Metrics:            observability.NewMetrics(),
		Opportunities:      mktusecases.OpportunityConfig{Enabled: true},
		Flags: mktusecases.Flags{ProjectionEnabled: true, OrganizationAcceptEnabled: true,
			AssignmentEnabled: true, ProviderDirectAcceptEnabled: true, ExecutionStartEnabled: true,
			EnabledSourceServices: map[string]bool{mktmodels.SourceDispatch: true}},
	})
	w.corporate = rowsRouter(t, pool, func(g *gin.RouterGroup, a *accesscontrol.Authorizer, s *idempotency.Store) {
		mkthttp.NewHandler(w.service, a, s).RegisterTenantRoutes(g)
	})
	w.internal = s66InternalRouter(t, w.service)
	return w
}

// s66InternalRouter mounts the production provider read and decision routes
// behind the production internal group (HMAC, then the caller allowlist).
// The back-office caller is allowlisted on purpose: it authenticates fine,
// so only the provider-decision boundary itself can refuse it.
func s66InternalRouter(t *testing.T, service *mktusecases.Service) http.Handler {
	t.Helper()
	handler := mkthttp.NewInternalHandler(service, []string{s66DispatchCall, s66BackOffice})
	return app.BuildRouter(app.Options{
		Config:      config.Config{AppEnv: "test", MaxRequestBodyBytes: 1 << 20},
		Metrics:     observability.NewMetrics(),
		TokenSigner: auth.NewTokenSigner([]byte("section66-user-token-secret")),
		Verifier: serviceauth.NewVerifier(serviceauth.Secrets{
			s66DispatchCall: []byte(s66CallerSecret),
			s66BackOffice:   []byte(s66CallerSecret),
		}, time.Minute),
		InternalRoutes: func(group *gin.RouterGroup) {
			mkthttp.RegisterProviderReadRoutes(group, handler)
			mkthttp.RegisterProviderResponseRoutes(group, handler)
		},
	})
}

type s66Response struct {
	Status int
	Data   json.RawMessage
	Error  struct {
		Code   string `json:"code"`
		Reason string `json:"reason"`
	}
	Raw string
}

// s66Internal issues one internal call. caller "" sends no service
// signature; bearer, when set, is sent as an Authorization header.
func s66Internal(t *testing.T, router http.Handler, caller, bearer, method, path string, body any) s66Response {
	t.Helper()
	var encoded []byte
	if body != nil {
		var err error
		if encoded, err = json.Marshal(body); err != nil {
			t.Fatalf("encode: %v", err)
		}
	}
	req := httptest.NewRequest(method, "/internal/fleet-partner/v1"+path, bytes.NewReader(encoded))
	req.Header.Set("Content-Type", "application/json")
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	if caller != "" {
		if err := serviceauth.SignRequest(req, caller, []byte(s66CallerSecret), encoded, time.Now()); err != nil {
			t.Fatalf("sign: %v", err)
		}
	}
	recorder := httptest.NewRecorder()
	router.ServeHTTP(recorder, req)
	out := s66Response{Status: recorder.Code, Raw: recorder.Body.String()}
	var envelope struct {
		Data  json.RawMessage `json:"data"`
		Error struct {
			Code   string `json:"code"`
			Reason string `json:"reason"`
		} `json:"error"`
	}
	_ = json.Unmarshal(recorder.Body.Bytes(), &envelope)
	out.Data, out.Error = envelope.Data, envelope.Error
	return out
}

func (r s66Response) object(t *testing.T) map[string]any {
	t.Helper()
	out := map[string]any{}
	if err := json.Unmarshal(r.Data, &out); err != nil {
		t.Fatalf("decode (status %d): %v body=%s", r.Status, err, r.Raw)
	}
	return out
}

func (r s66Response) items(t *testing.T) []map[string]any {
	t.Helper()
	var page struct {
		Items []map[string]any `json:"items"`
	}
	if err := json.Unmarshal(r.Data, &page); err != nil {
		t.Fatalf("decode page (status %d): %v body=%s", r.Status, err, r.Raw)
	}
	return page.Items
}

// s66Decision is a provider decision body as the owning service relays it.
func s66Decision(providerID, clientResponseID string, extra map[string]any) map[string]any {
	body := map[string]any{
		"providerId": providerID, "providerService": "DISPATCH",
		"providerSessionId": "sess-" + clientResponseID, "clientResponseId": clientResponseID,
		"deviceId": "device-s66",
	}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func s66Actions(t *testing.T, value any) []string {
	t.Helper()
	raw, _ := value.([]any)
	out := make([]string, 0, len(raw))
	for _, item := range raw {
		out = append(out, item.(string))
	}
	return out
}

func s66RequireAcceptDecline(t *testing.T, what string, value any) {
	t.Helper()
	actions := s66Actions(t, value)
	if len(actions) != 2 || actions[0] != "accept" || actions[1] != "decline" {
		t.Fatalf("%s allowedActions = %v, want [accept decline]", what, actions)
	}
}

// openOffer opens one platform offer for organization A in the given
// operating mode, with one fresh managed provider.
func (w *s66World) openOffer(t *testing.T, mode string) (*mktmodels.RequestProjection, *mktmodels.Offer, *providermodels.Membership) {
	t.Helper()
	membership := seedProviderMembership(t, w.pool, w.orgs.A.Org, ids.New("s66drv"))
	setOperatingMode(t, w.pool, w.orgs.A.Org, mode)
	requestID := ids.New("req")
	raw, event := sourceEvent(t, s1112Dispatch, ids.New("evt"), mktusecases.EventRequestOffered,
		"REQUEST", requestID, 2, offeredPayload(requestID, 10*time.Minute))
	if result := ingest(t, w.service, raw, event); result.Status != mktusecases.IngestAccepted {
		t.Fatalf("offered event = %+v", result)
	}
	projection := projectionFor(t, w.pool, w.orgs.A.Org, requestID)
	return projection, offerFor(t, w.pool, w.orgs.A.Org, projection.ID), membership
}

func (w *s66World) tenant() tenant.Context {
	return tenant.Context{OrganizationID: w.orgs.A.Org, OrganizationUserID: w.dispatcher.Member,
		ActorType: tenant.ActorTypeOrganizationUser, ActorID: w.dispatcher.Member, CorrelationID: "s66"}
}

func s66Status(t *testing.T, pool *pgxpool.Pool, assignmentID string) string {
	t.Helper()
	var status string
	if err := pool.QueryRow(context.Background(),
		`SELECT status FROM fleet_partner_provider_assignments WHERE id = $1`, assignmentID).Scan(&status); err != nil {
		t.Fatalf("read assignment status: %v", err)
	}
	return status
}

func s66Responses(t *testing.T, pool *pgxpool.Pool, assignmentID string) int {
	t.Helper()
	return countWhere(t, pool, `SELECT count(*) FROM fleet_partner_assignment_responses WHERE assignment_id = $1`, assignmentID)
}

func s66LiveHolds(t *testing.T, pool *pgxpool.Pool, assignmentID string) int {
	t.Helper()
	return countWhere(t, pool, `SELECT count(*) FROM fleet_partner_assignment_reservations
		WHERE assignment_id = $1 AND released_at IS NULL`, assignmentID)
}

func s66Code(err error) (int, apperrors.Code) {
	appErr := apperrors.From(err)
	return appErr.Status, appErr.Code
}

// s66AssignmentFor returns the single assignment created for a projection.
func s66AssignmentFor(t *testing.T, pool *pgxpool.Pool, organizationID, projectionID string) *mktmodels.Assignment {
	t.Helper()
	var id string
	if err := pool.QueryRow(context.Background(), `SELECT id FROM fleet_partner_provider_assignments
		WHERE organization_id = $1 AND request_projection_id = $2 ORDER BY created_at DESC LIMIT 1`,
		organizationID, projectionID).Scan(&id); err != nil {
		t.Fatalf("load assignment: %v", err)
	}
	assignment, err := mktrepos.NewAssignmentRepository(pool).GetByID(context.Background(), organizationID, id)
	if err != nil {
		t.Fatalf("reload assignment: %v", err)
	}
	return assignment
}

// TestSection66_ASN001_CentralizedCompanyAssignsProviderStillSeesAcceptAndDecline:
// in CENTRALIZED mode the dispatcher accepts for the organization and assigns
// a provider; the provider's own view of that assignment always carries
// Accept and Decline, no response exists until the provider acts, and only
// the provider's own Accept moves it.
func TestSection66_ASN001_CentralizedCompanyAssignsProviderStillSeesAcceptAndDecline(t *testing.T) {
	w := newS66World(t, "S66 ASN001")
	projection, offer, provider := w.openOffer(t, mktmodels.ModeCentralized)
	providerID := *provider.ProviderID

	// CENTRALIZED: the provider receives no offer of their own.
	if items := s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
		"/providers/"+providerID+"/offers", nil).items(t); len(items) != 0 {
		t.Fatalf("centralized provider offers = %v, want none", items)
	}

	rowsExpect(t, rowsDo(t, w.corporate, w.dispatcher, http.MethodPost,
		"/fleet-partner/v1/marketplace/offers/"+offer.ID+"/accept",
		map[string]any{"expectedVersion": offer.Version}, nil), http.StatusOK, "dispatcher accept")
	created := rowsExpect(t, rowsDo(t, w.corporate, w.dispatcher, http.MethodPost,
		"/fleet-partner/v1/marketplace/requests/"+projection.ID+"/assign",
		map[string]any{"membershipId": provider.ID}, nil), http.StatusCreated, "dispatcher assign").Object(t)
	assignmentID, _ := created["id"].(string)
	if assignmentID == "" || created["status"] != mktmodels.AssignmentPendingProviderResponse {
		t.Fatalf("assignment = %v", created)
	}

	// The provider's pull view: pending, both actions, deadline in the future.
	view := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
		"/providers/"+providerID+"/assignments/"+assignmentID, nil), "provider assignment read").object(t)
	if view["status"] != mktmodels.AssignmentPendingProviderResponse {
		t.Fatalf("provider view status = %v", view["status"])
	}
	s66RequireAcceptDecline(t, "provider view", view["allowedActions"])
	// Company acceptance plus assignment is NOT provider acceptance.
	if got := s66Responses(t, w.pool, assignmentID); got != 0 {
		t.Fatalf("responses before the provider acted = %d, want 0", got)
	}

	accepted := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodPost,
		"/assignments/"+assignmentID+"/provider-accept",
		s66Decision(providerID, "s66-001-accept", nil)), "provider accept").object(t)
	if accepted["status"] != mktmodels.AssignmentAccepted {
		t.Fatalf("after provider accept = %v", accepted)
	}
	if got := countWhere(t, w.pool, `SELECT count(*) FROM fleet_partner_assignment_responses
		WHERE assignment_id = $1 AND membership_id = $2 AND response = 'ACCEPTED'`, assignmentID, provider.ID); got != 1 {
		t.Fatalf("provider acceptance rows = %d, want 1", got)
	}
}

// rowsResponseOK fails unless an internal call returned 200.
func rowsResponseOK(t *testing.T, r s66Response, what string) s66Response {
	t.Helper()
	if r.Status != http.StatusOK {
		t.Fatalf("%s: status %d, body=%s", what, r.Status, r.Raw)
	}
	return r
}

// TestSection66_ASN002_DelegatedOfferReachesProviderAndCompanySettles: in
// DELEGATED mode the offer reaches the eligible managed provider with Accept
// and Decline, and the canonical execution the provider's acceptance starts
// names the ORGANIZATION as settlement owner, distinct from the provider who
// executes.
func TestSection66_ASN002_DelegatedOfferReachesProviderAndCompanySettles(t *testing.T) {
	w := newS66World(t, "S66 ASN002")
	_, offer, provider := w.openOffer(t, mktmodels.ModeDelegated)
	providerID := *provider.ProviderID

	items := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
		"/providers/"+providerID+"/offers", nil), "provider offers").items(t)
	if len(items) != 1 || items[0]["offerId"] != offer.ID {
		t.Fatalf("provider offers = %v, want offer %s", items, offer.ID)
	}
	s66RequireAcceptDecline(t, "provider offer list", items[0]["allowedActions"])
	single := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
		"/providers/"+providerID+"/offers/"+offer.ID, nil), "provider offer").object(t)
	s66RequireAcceptDecline(t, "provider offer", single["allowedActions"])

	accepted := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodPost,
		"/marketplace-offers/"+offer.ID+"/provider-accept",
		s66Decision(providerID, "s66-002-accept", map[string]any{"dispatchReservationId": "rsv-s66-002"})),
		"provider offer accept").object(t)
	assignmentID, _ := accepted["assignmentId"].(string)
	if assignmentID == "" {
		t.Fatalf("offer accept = %v", accepted)
	}

	result, err := w.service.RunExecutionStart(context.Background(), mktusecases.ExecutionStartWorkerConfig{})
	if err != nil || result.Confirmed != 1 {
		t.Fatalf("execution start = %+v, %v; want one confirmed", result, err)
	}
	w.execution.mu.Lock()
	confirm := w.execution.lastConfirm
	w.execution.mu.Unlock()
	if confirm.SettlementOrganizationID != w.orgs.A.Org {
		t.Fatalf("settlement organization = %q, want the company %q", confirm.SettlementOrganizationID, w.orgs.A.Org)
	}
	if confirm.ExecutingProviderID != providerID || confirm.OrganizationMembershipID != provider.ID {
		t.Fatalf("executing provider = %q membership %q", confirm.ExecutingProviderID, confirm.OrganizationMembershipID)
	}
	if confirm.SettlementOrganizationID == confirm.ExecutingProviderID {
		t.Fatal("the settling organization and the executing provider must be distinct")
	}
}

// TestSection66_ASN003_HybridDispatcherAndProviderRaceHasOneWinner: in HYBRID
// mode a dispatcher accepting for the company and a provider accepting the
// same offer directly race. Exactly one organization acceptance commits, the
// loser receives a stable conflict, and when the company wins the provider it
// assigns still has to accept explicitly.
func TestSection66_ASN003_HybridDispatcherAndProviderRaceHasOneWinner(t *testing.T) {
	w := newS66World(t, "S66 ASN003")
	ctx := context.Background()
	dispatcherWins, providerWins := 0, 0

	for iteration := 0; iteration < 6; iteration++ {
		projection, offer, provider := w.openOffer(t, mktmodels.ModeHybrid)
		providerID := *provider.ProviderID

		var dispatcherErr, providerErr error
		start := make(chan struct{})
		var wg sync.WaitGroup
		wg.Add(2)
		go func() {
			defer wg.Done()
			<-start
			_, dispatcherErr = w.service.AcceptForOrganization(ctx, w.modes, mktusecases.AcceptForOrganizationInput{
				Tenant: w.tenant(), ProjectionID: projection.ID, IdempotencyKey: ids.New("idem")})
		}()
		go func() {
			defer wg.Done()
			<-start
			_, providerErr = w.service.AcceptOffer(ctx, mktusecases.OfferResponseInput{
				Actor:   mktusecases.ProviderActor{ExecutingProviderID: providerID, SourceService: mktmodels.SourceDispatch},
				OfferID: offer.ID, ClientResponseID: ids.New("s66-003"),
			})
		}()
		close(start)
		wg.Wait()

		if (dispatcherErr == nil) == (providerErr == nil) {
			t.Fatalf("iteration %d: dispatcher=%v provider=%v; exactly one must win", iteration, dispatcherErr, providerErr)
		}
		loser := dispatcherErr
		if loser == nil {
			loser = providerErr
		}
		if status, code := s66Code(loser); status != http.StatusConflict {
			t.Fatalf("iteration %d: loser = %d %s (%v); want a stable 409 conflict", iteration, status, code, loser)
		}
		if got := countWhere(t, w.pool, `SELECT count(*) FROM fleet_partner_organization_acceptances
			WHERE offer_id = $1`, offer.ID); got != 1 {
			t.Fatalf("iteration %d: organization acceptances = %d, want 1", iteration, got)
		}
		liveAssignments := countWhere(t, w.pool, `SELECT count(*) FROM fleet_partner_provider_assignments
			WHERE request_projection_id = $1`, projection.ID)

		if providerErr == nil {
			providerWins++
			assignment := s66AssignmentFor(t, w.pool, w.orgs.A.Org, projection.ID)
			if liveAssignments != 1 || assignment.Status != mktmodels.AssignmentAccepted || s66Responses(t, w.pool, assignment.ID) != 1 {
				t.Fatalf("iteration %d: provider won but assignments=%d status=%s", iteration, liveAssignments, assignment.Status)
			}
			continue
		}

		// The company won. It reserved the request; no provider has said yes.
		dispatcherWins++
		if liveAssignments != 0 {
			t.Fatalf("iteration %d: dispatcher acceptance created %d assignments", iteration, liveAssignments)
		}
		assignment, err := w.service.Assign(ctx, mktusecases.AssignInput{Tenant: w.tenant(),
			ProjectionID: projection.ID, MembershipID: provider.ID, IdempotencyKey: ids.New("idem")})
		if err != nil {
			t.Fatalf("iteration %d: assign after company win: %v", iteration, err)
		}
		stored := s66AssignmentFor(t, w.pool, w.orgs.A.Org, projection.ID)
		if stored.Status != mktmodels.AssignmentPendingProviderResponse || s66Responses(t, w.pool, assignment.ID) != 0 {
			t.Fatalf("iteration %d: assignment auto-accepted: status=%s", iteration, stored.Status)
		}
		actions := stored.AllowedActions(time.Now())
		if len(actions) != 2 || actions[0] != "accept" || actions[1] != "decline" {
			t.Fatalf("iteration %d: allowedActions = %v", iteration, actions)
		}
		if _, err := w.service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
			Actor:        mktusecases.ProviderActor{ExecutingProviderID: providerID, SourceService: mktmodels.SourceDispatch},
			AssignmentID: assignment.ID, ClientResponseID: ids.New("s66-003-assign"),
		}); err != nil {
			t.Fatalf("iteration %d: explicit provider accept: %v", iteration, err)
		}
		if s66Status(t, w.pool, assignment.ID) != mktmodels.AssignmentAccepted {
			t.Fatalf("iteration %d: explicit accept did not move the assignment", iteration)
		}
	}
	t.Logf("hybrid race outcomes: dispatcher=%d provider=%d", dispatcherWins, providerWins)
}

// TestSection66_ASN004_CompanyCannotRecordProviderAcceptance: no company-side
// caller can record a provider's acceptance. A corporate user's bearer token
// does not authenticate on the internal provider-decision route; an
// authenticated company-side service is refused with the catalogue's
// assignment_response_forbidden; so is an execution service asserting a
// provider who does not own the assignment. None of it records a response.
func TestSection66_ASN004_CompanyCannotRecordProviderAcceptance(t *testing.T) {
	f := newAckFixture(t, "S66 ASN004", "RC-S66-004", false)
	respond.UseSection63ErrorCodes(true)
	t.Cleanup(func() { respond.UseSection63ErrorCodes(false) })
	router := s66InternalRouter(t, f.service)
	path := "/assignments/" + f.assignment.ID + "/provider-accept"
	providerID := f.assignment.ExecutingProviderID

	token, err := auth.NewTokenSigner([]byte("section66-user-token-secret")).Sign(auth.Claims{
		Subject: "usr_company_dispatcher", Role: "organization_user", Service: "fleet-partner",
		SessionID: "sess-company", Type: "access", IssuedAt: time.Now().Unix(),
		ExpiresAt: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatalf("sign user token: %v", err)
	}
	if r := s66Internal(t, router, "", token, http.MethodPost, path,
		s66Decision(providerID, "s66-004-user", nil)); r.Status != http.StatusUnauthorized {
		t.Fatalf("corporate user token = %d, want 401; body=%s", r.Status, r.Raw)
	}

	for _, attempt := range []struct {
		name   string
		caller string
		body   map[string]any
	}{
		{"company back-office relaying the user", s66BackOffice, s66Decision(providerID, "s66-004-office", nil)},
		{"execution service asserting another provider", s66DispatchCall, s66Decision("prv-impersonated", "s66-004-other", nil)},
	} {
		r := s66Internal(t, router, attempt.caller, "", http.MethodPost, path, attempt.body)
		if r.Status != http.StatusForbidden || r.Error.Code != "assignment_response_forbidden" {
			t.Fatalf("%s = %d %q, want 403 assignment_response_forbidden; body=%s",
				attempt.name, r.Status, r.Error.Code, r.Raw)
		}
	}
	if got := s66Responses(t, f.pool, f.assignment.ID); got != 0 {
		t.Fatalf("refused attempts recorded %d responses", got)
	}
	if status := s66Status(t, f.pool, f.assignment.ID); status != mktmodels.AssignmentPendingProviderResponse {
		t.Fatalf("refused attempts moved the assignment to %s", status)
	}

	// The provider themselves, relayed by their own service, still can.
	r := s66Internal(t, router, s66DispatchCall, "", http.MethodPost, path,
		s66Decision(providerID, "s66-004-provider", nil))
	if r.Status != http.StatusOK || r.object(t)["status"] != mktmodels.AssignmentAccepted {
		t.Fatalf("provider accept = %d body=%s", r.Status, r.Raw)
	}
}

// TestSection66_ASN005_ConcurrentDuplicateAcceptsYieldOneResponse: concurrent
// accepts for one assignment, some sharing a clientResponseId and some not,
// produce exactly one response. Every call carrying the winning
// clientResponseId returns that same result (replayed); every other id is a
// conflict; a later exact replay returns the same result; reusing the id for
// a different decision is an idempotency conflict.
func TestSection66_ASN005_ConcurrentDuplicateAcceptsYieldOneResponse(t *testing.T) {
	f := newAckFixture(t, "S66 ASN005", "RC-S66-005", true)
	ctx := context.Background()
	actor := mktusecases.ProviderActor{ExecutingProviderID: f.assignment.ExecutingProviderID,
		SourceService: mktmodels.SourceDispatch}

	clientIDs := []string{"dup-a", "dup-a", "dup-a", "dup-b1", "dup-b2", "dup-b3"}
	results := make([]*mktusecases.AssignmentResult, len(clientIDs))
	errs := make([]error, len(clientIDs))
	start := make(chan struct{})
	var wg sync.WaitGroup
	for index := range clientIDs {
		wg.Add(1)
		go func(slot int) {
			defer wg.Done()
			<-start
			results[slot], errs[slot] = f.service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
				Actor: actor, AssignmentID: f.assignment.ID, ClientResponseID: clientIDs[slot]})
		}(index)
	}
	close(start)
	wg.Wait()

	if got := s66Responses(t, f.pool, f.assignment.ID); got != 1 {
		t.Fatalf("responses = %d, want exactly 1", got)
	}
	var winner string
	if err := f.pool.QueryRow(ctx, `SELECT client_response_id FROM fleet_partner_assignment_responses
		WHERE assignment_id = $1`, f.assignment.ID).Scan(&winner); err != nil {
		t.Fatalf("read winner: %v", err)
	}
	fresh := 0
	for slot, id := range clientIDs {
		if id == winner {
			if errs[slot] != nil {
				t.Fatalf("call %d with the winning id %q failed: %v", slot, id, errs[slot])
			}
			if results[slot].Assignment.ID != f.assignment.ID || results[slot].Assignment.Status != mktmodels.AssignmentAccepted {
				t.Fatalf("call %d returned %s/%s", slot, results[slot].Assignment.ID, results[slot].Assignment.Status)
			}
			if !results[slot].Replayed {
				fresh++
			}
			continue
		}
		if status, code := s66Code(errs[slot]); status != http.StatusConflict {
			t.Fatalf("call %d with losing id %q = %d %s (%v), want 409", slot, id, status, code, errs[slot])
		}
	}
	if fresh != 1 {
		t.Fatalf("non-replayed successes = %d, want exactly 1", fresh)
	}

	replay, err := f.service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor: actor, AssignmentID: f.assignment.ID, ClientResponseID: winner})
	if err != nil || !replay.Replayed || replay.Assignment.Status != mktmodels.AssignmentAccepted {
		t.Fatalf("exact replay = %+v, %v", replay, err)
	}
	_, err = f.service.DeclineAssignmentForProvider(ctx, mktusecases.DeclineAssignmentInput{
		Actor: actor, AssignmentID: f.assignment.ID, ClientResponseID: winner,
		ReasonCode: mktmodels.DeclineAlreadyEngaged})
	if status, _ := s66Code(err); status != http.StatusConflict {
		t.Fatalf("reusing the id for a decline = %v, want a 409 conflict", err)
	}
	if got := s66Responses(t, f.pool, f.assignment.ID); got != 1 {
		t.Fatalf("responses after replays = %d, want 1", got)
	}
}

// s66AssignmentWithAsset seeds a pending assignment that holds both the
// provider and a vehicle.
func s66AssignmentWithAsset(t *testing.T, f *ackFixture, vehicleID string) {
	t.Helper()
	ctx := context.Background()
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_assignments SET asset_reference = $2 WHERE id = $1`,
		f.assignment.ID, vehicleID); err != nil {
		t.Fatalf("set asset: %v", err)
	}
	if err := database.WithinTx(ctx, f.pool, func(tx pgx.Tx) error {
		return f.repo.HoldReservation(ctx, tx, f.orgID, f.assignment.ID, mktmodels.ResourceAsset, vehicleID)
	}); err != nil {
		t.Fatalf("hold asset: %v", err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_marketplace_request_projections SET projection_status = $2 WHERE id = $1`,
		f.projection.ID, mktmodels.ProjectionAssignmentPending); err != nil {
		t.Fatalf("projection status: %v", err)
	}
	reloaded, err := f.repo.GetByID(ctx, f.orgID, f.assignment.ID)
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	f.assignment = reloaded
}

// TestSection66_ASN006_DeclineReleasesReservationsAndStartsReassignment: a
// valid decline inside the pending window declines the assignment, releases
// the provider and asset holds and opens a reassignment case.
func TestSection66_ASN006_DeclineReleasesReservationsAndStartsReassignment(t *testing.T) {
	f := newAckFixture(t, "S66 ASN006", "RC-S66-006", false)
	ctx := context.Background()
	s66AssignmentWithAsset(t, f, "veh-s66-006")
	if got := s66LiveHolds(t, f.pool, f.assignment.ID); got != 2 {
		t.Fatalf("holds before decline = %d, want provider + asset", got)
	}

	result, err := f.service.DeclineAssignmentForProvider(ctx, mktusecases.DeclineAssignmentInput{
		Actor:        mktusecases.ProviderActor{ExecutingProviderID: f.assignment.ExecutingProviderID, SourceService: mktmodels.SourceDispatch},
		AssignmentID: f.assignment.ID, ClientResponseID: "s66-006-decline",
		ReasonCode: mktmodels.DeclineExcessiveDistance, ExpectedVersion: f.assignment.Version})
	if err != nil {
		t.Fatalf("decline: %v", err)
	}
	if result.Assignment.Status != mktmodels.AssignmentDeclined || len(result.AllowedActions) != 0 {
		t.Fatalf("decline result = %s %v", result.Assignment.Status, result.AllowedActions)
	}
	if status := s66Status(t, f.pool, f.assignment.ID); status != mktmodels.AssignmentDeclined {
		t.Fatalf("stored status = %s", status)
	}
	if got := s66LiveHolds(t, f.pool, f.assignment.ID); got != 0 {
		t.Fatalf("holds after decline = %d, want 0", got)
	}
	if held, err := f.repo.CountHeld(ctx, mktmodels.ResourceProvider, f.membership.ID); err != nil || held != 0 {
		t.Fatalf("provider still held: %d, %v", held, err)
	}
	if got := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_reassignment_cases
		WHERE origin_assignment_id = $1 AND trigger = 'DECLINED' AND status = 'OPEN'
		  AND requires_human_review = false AND excluded_membership_ids ? $2`,
		f.assignment.ID, f.membership.ID); got != 1 {
		t.Fatalf("open reassignment cases = %d, want 1", got)
	}
	if got := rowsOutboxCount(t, f.pool, f.assignment.ID, "organization.assignment.reassignment_required.v1"); got != 1 {
		t.Fatalf("reassignment_required events = %d, want 1", got)
	}
	if p, _ := mktrepos.NewProjectionRepository(f.pool).GetByID(ctx, f.orgID, f.projection.ID); p == nil ||
		p.ProjectionStatus != mktmodels.ProjectionOrganizationAccepted {
		t.Fatalf("projection must return to ORGANIZATION_ACCEPTED for reassignment: %+v", p)
	}
}

// TestSection66_ASN007_UnsafeVehicleDeclineOpensReviewWithoutPenalty: an
// UNSAFE_VEHICLE decline is accepted, opens safety/inspection follow-ups and a
// human-reviewed reassignment, and creates no deduction, compensation item or
// membership sanction.
func TestSection66_ASN007_UnsafeVehicleDeclineOpensReviewWithoutPenalty(t *testing.T) {
	f := newAckFixture(t, "S66 ASN007", "RC-S66-007", false)
	ctx := context.Background()
	s66AssignmentWithAsset(t, f, "veh-s66-007")

	if _, err := f.service.DeclineAssignmentForProvider(ctx, mktusecases.DeclineAssignmentInput{
		Actor:        mktusecases.ProviderActor{ExecutingProviderID: f.assignment.ExecutingProviderID, SourceService: mktmodels.SourceDispatch},
		AssignmentID: f.assignment.ID, ClientResponseID: "s66-007-unsafe",
		ReasonCode: mktmodels.DeclineUnsafeVehicle, Note: "brakes soft"}); err != nil {
		t.Fatalf("unsafe decline must always be available: %v", err)
	}

	rows, err := f.pool.Query(ctx, `SELECT action_type, safety_related FROM fleet_partner_decline_followup_actions
		WHERE membership_id = $1 ORDER BY action_type`, f.membership.ID)
	if err != nil {
		t.Fatalf("followups: %v", err)
	}
	got := map[string]bool{}
	for rows.Next() {
		var action string
		var safety bool
		if err := rows.Scan(&action, &safety); err != nil {
			t.Fatalf("scan: %v", err)
		}
		if !safety {
			t.Fatalf("follow-up %s not flagged safety-related", action)
		}
		got[action] = true
	}
	rows.Close()
	for _, want := range []string{mktmodels.FollowupSafetyAlert, mktmodels.FollowupInspectionCandidate,
		mktmodels.FollowupRequestVehicleBlock} {
		if !got[want] {
			t.Fatalf("follow-ups = %v, missing %s", got, want)
		}
	}
	if len(got) != 3 {
		t.Fatalf("follow-ups = %v, want exactly the three review actions", got)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_reassignment_cases
		WHERE origin_assignment_id = $1 AND requires_human_review = true`, f.assignment.ID); n != 1 {
		t.Fatalf("human-reviewed reassignment cases = %d, want 1", n)
	}
	if n := rowsOutboxCount(t, f.pool, f.assignment.ID, "organization.assignment.safety_followup_requested.v1"); n != 1 {
		t.Fatalf("safety follow-up events = %d, want 1", n)
	}

	// No automatic deduction or discipline of any kind.
	for what, query := range map[string]string{
		"approved deduction":    `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE provider_membership_id = $1`,
		"compensation item":     `SELECT count(*) FROM fleet_partner_provider_compensation_items WHERE membership_id = $1`,
		"membership sanction":   `SELECT count(*) FROM fleet_partner_provider_membership_history WHERE membership_id = $1 AND to_status IN ('SUSPENDED','REMOVED','ENDING')`,
		"membership not active": `SELECT count(*) FROM fleet_partner_organization_provider_memberships WHERE id = $1 AND status <> 'ACTIVE'`,
	} {
		if n := countWhere(t, f.pool, query, f.membership.ID); n != 0 {
			t.Fatalf("unsafe-vehicle decline created %d %s rows", n, what)
		}
	}
}

// TestSection66_ASN008_ExpiryWorkerAndAcceptRaceToOneTerminalOutcome: the
// expiry worker and a provider's accept race at the deadline. Under the row
// lock exactly one terminal outcome commits: ACCEPTED with one response, or
// EXPIRED with no response and an expiry reassignment case — never both.
func TestSection66_ASN008_ExpiryWorkerAndAcceptRaceToOneTerminalOutcome(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S66 ASN008", "RC-S66-008")
	expiry := newIngestionService(pool)
	accepted, expired := 0, 0

	for iteration := 0; iteration < 8; iteration++ {
		projection := seedProjection(t, pool, org.ID, ids.New("req-s66-008"), mktmodels.ProjectionOrganizationAccepted)
		membership := seedProviderMembership(t, pool, org.ID, ids.New("drv-s66-008"))
		assignment := seedAssignment(t, pool, org.ID, projection.ID, membership, time.Now().Add(time.Hour))
		// The deadline has just passed in database time, while the provider's
		// request was stamped a moment before it: the real boundary.
		var deadline time.Time
		if err := pool.QueryRow(ctx, `UPDATE fleet_partner_provider_assignments
			SET response_deadline = now() - interval '200 milliseconds' WHERE id = $1
			RETURNING response_deadline`, assignment.ID).Scan(&deadline); err != nil {
			t.Fatalf("move deadline: %v", err)
		}
		acceptor := mktusecases.NewService(mktusecases.Options{
			Pool:               pool,
			Projections:        mktrepos.NewProjectionRepository(pool),
			Offers:             mktrepos.NewOfferRepository(pool),
			Assignments:        mktrepos.NewAssignmentRepository(pool),
			ExecutionStarts:    mktrepos.NewExecutionStartRepository(pool),
			Trips:              mktrepos.NewTripRepository(pool),
			Commands:           mktrepos.NewCommandRepository(pool),
			DurableEligibility: newEligibilityService(pool, healthyAuthority("", "")),
			Events:             events.NewDomainPublisher(events.NewOutboxRepository(pool)),
			Now:                func() time.Time { return deadline.Add(-time.Second) },
		})

		var acceptErr, expireErr error
		var expiredCount int
		start := make(chan struct{})
		var wg sync.WaitGroup
		wg.Add(2)
		go func() {
			defer wg.Done()
			<-start
			_, acceptErr = acceptor.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
				Actor:        mktusecases.ProviderActor{ExecutingProviderID: *membership.ProviderID, SourceService: mktmodels.SourceDispatch},
				AssignmentID: assignment.ID, ClientResponseID: ids.New("s66-008")})
		}()
		go func() {
			defer wg.Done()
			<-start
			// Stagger the worker across iterations so both orders of the
			// race occur: sometimes it claims first, sometimes the
			// provider already holds the row lock.
			time.Sleep(time.Duration(iteration%4) * 40 * time.Millisecond)
			expiredCount, expireErr = expiry.ExpireAssignments(ctx, 10)
		}()
		close(start)
		wg.Wait()
		if expireErr != nil {
			t.Fatalf("iteration %d: expiry worker: %v", iteration, expireErr)
		}

		status := s66Status(t, pool, assignment.ID)
		responses := s66Responses(t, pool, assignment.ID)
		expiryCases := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_reassignment_cases
			WHERE origin_assignment_id = $1 AND trigger = 'EXPIRED'`, assignment.ID)
		switch status {
		case mktmodels.AssignmentAccepted:
			accepted++
			if acceptErr != nil || expiredCount != 0 || responses != 1 || expiryCases != 0 {
				t.Fatalf("iteration %d: ACCEPTED but acceptErr=%v expired=%d responses=%d cases=%d",
					iteration, acceptErr, expiredCount, responses, expiryCases)
			}
		case mktmodels.AssignmentExpired:
			expired++
			if acceptErr == nil || expiredCount != 1 || responses != 0 || expiryCases != 1 {
				t.Fatalf("iteration %d: EXPIRED but acceptErr=%v expired=%d responses=%d cases=%d",
					iteration, acceptErr, expiredCount, responses, expiryCases)
			}
			if s, _ := s66Code(acceptErr); s != http.StatusConflict {
				t.Fatalf("iteration %d: losing accept = %v, want 409", iteration, acceptErr)
			}
			if held := s66LiveHolds(t, pool, assignment.ID); held != 0 {
				t.Fatalf("iteration %d: expired assignment still holds %d", iteration, held)
			}
		default:
			t.Fatalf("iteration %d: status = %s, want exactly one terminal outcome", iteration, status)
		}
	}
	t.Logf("deadline race outcomes: accepted=%d expired=%d", accepted, expired)
}

// TestSection66_ASN009_RestrictedAssetFailsAcceptAndIsReassigned: the vehicle
// on a pending assignment becomes restricted before the provider accepts.
// Acceptance fails with the stable precondition code, and the assignment is
// resolved (cancelled, holds released, ELIGIBILITY_LOST reassignment case) —
// it is not left pending until expiry.
func TestSection66_ASN009_RestrictedAssetFailsAcceptAndIsReassigned(t *testing.T) {
	ctx := context.Background()
	f := newAckFixture(t, "S66 ASN009", "RC-S66-009", false)
	s66RestrictedAssetScenario(t, ctx, f)
}

// TestSection66_ASN009_UnknownEligibilityLeavesAssignmentPending is the
// control: an authority that cannot answer is NOT a decided ineligibility, so
// the assignment stays pending for a retry rather than being resolved.
func TestSection66_ASN009_UnknownEligibilityLeavesAssignmentPending(t *testing.T) {
	ctx := context.Background()
	unknown := newAckFixture(t, "S66 ASN009 Unknown", "RC-S66-009U", false)
	s66AssignmentWithAsset(t, unknown, "veh-s66-009u")
	authority := healthyAuthority(providerIdentity(unknown.membership), "")
	authority.vehicleErr = errors.New("vehicle authority timeout")
	unknownService := newAcknowledgementService(unknown.pool, newEligibilityService(unknown.pool, authority))
	_, err := unknownService.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor:        mktusecases.ProviderActor{ExecutingProviderID: unknown.assignment.ExecutingProviderID, SourceService: mktmodels.SourceDispatch},
		AssignmentID: unknown.assignment.ID, ClientResponseID: "s66-009-unknown"})
	if status, code := s66Code(err); status != http.StatusServiceUnavailable {
		t.Fatalf("unreachable authority = %d %s (%v), want 503", status, code, err)
	}
	if status := s66Status(t, unknown.pool, unknown.assignment.ID); status != mktmodels.AssignmentPendingProviderResponse {
		t.Fatalf("an unknown answer resolved the assignment to %s", status)
	}
}

func s66RestrictedAssetScenario(t *testing.T, ctx context.Context, f *ackFixture) {
	t.Helper()
	s66AssignmentWithAsset(t, f, "veh-s66-009")
	restricted := healthyAuthority(providerIdentity(f.membership), "")
	restricted.vehicle.Restricted = true
	restricted.vehicle.RestrictionState = "SAFETY_BLOCK"
	service := newAcknowledgementService(f.pool, newEligibilityService(f.pool, restricted))

	_, err := service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor:        mktusecases.ProviderActor{ExecutingProviderID: f.assignment.ExecutingProviderID, SourceService: mktmodels.SourceDispatch},
		AssignmentID: f.assignment.ID, ClientResponseID: "s66-009-accept"})
	status, code := s66Code(err)
	if status != http.StatusConflict || code != mktusecases.AcceptancePreconditionFailed {
		t.Fatalf("accept on a restricted asset = %d %s (%v), want 409 %s", status, code, err,
			mktusecases.AcceptancePreconditionFailed)
	}
	if got := s66Responses(t, f.pool, f.assignment.ID); got != 0 {
		t.Fatalf("a refused acceptance recorded %d responses", got)
	}
	if status := s66Status(t, f.pool, f.assignment.ID); status != mktmodels.AssignmentCancelled {
		t.Fatalf("assignment = %s, want CANCELLED (resolved, not left pending)", status)
	}
	if got := s66LiveHolds(t, f.pool, f.assignment.ID); got != 0 {
		t.Fatalf("holds after eligibility loss = %d, want 0", got)
	}
	if got := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_reassignment_cases
		WHERE origin_assignment_id = $1 AND trigger = 'ELIGIBILITY_LOST' AND status = 'OPEN'
		  AND excluded_membership_ids ? $2`, f.assignment.ID, f.membership.ID); got != 1 {
		t.Fatalf("ELIGIBILITY_LOST reassignment cases = %d, want 1", got)
	}
	if p, _ := mktrepos.NewProjectionRepository(f.pool).GetByID(ctx, f.orgID, f.projection.ID); p == nil ||
		p.ProjectionStatus != mktmodels.ProjectionOrganizationAccepted {
		t.Fatalf("projection must return to ORGANIZATION_ACCEPTED: %+v", p)
	}
	for _, event := range []string{"organization.assignment.cancelled.v1", "organization.assignment.reassignment_required.v1"} {
		if got := rowsOutboxCount(t, f.pool, f.assignment.ID, event); got != 1 {
			t.Fatalf("%s events = %d, want 1", event, got)
		}
	}
	if got := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records
		WHERE action = 'assignment.eligibility_lost' AND resource_id = $1`, f.assignment.ID); got != 1 {
		t.Fatalf("eligibility-lost audit rows = %d, want 1", got)
	}
	// A retry is refused the same way and changes nothing further.
	_, err = service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor:        mktusecases.ProviderActor{ExecutingProviderID: f.assignment.ExecutingProviderID, SourceService: mktmodels.SourceDispatch},
		AssignmentID: f.assignment.ID, ClientResponseID: "s66-009-retry"})
	if status, _ := s66Code(err); status != http.StatusConflict {
		t.Fatalf("retry = %v, want 409", err)
	}
}

// s66FailingPublisher fails every publication of an assignment-created event,
// standing in for the push transport being down.
type s66FailingPublisher struct {
	mu    sync.Mutex
	calls int
}

func (p *s66FailingPublisher) Publish(_ context.Context, record events.OutboxRecord) error {
	if record.EventType == "organization.assignment.created.v1" {
		p.mu.Lock()
		p.calls++
		p.mu.Unlock()
	}
	return errors.New("push gateway unavailable")
}

func (p *s66FailingPublisher) count() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.calls
}

// TestSection66_ASN010_PushFailureDoesNotLoseTheAssignment: the push for a new
// assignment fails, yet the assignment is committed; the provider pulls it
// through the provider read route, sees Accept and Decline before the
// deadline and accepts.
func TestSection66_ASN010_PushFailureDoesNotLoseTheAssignment(t *testing.T) {
	w := newS66World(t, "S66 ASN010")
	ctx := context.Background()
	provider := seedProviderMembership(t, w.pool, w.orgs.A.Org, ids.New("s66drv"))
	projection := seedProjection(t, w.pool, w.orgs.A.Org, ids.New("req-s66-010"), mktmodels.ProjectionOrganizationAccepted)
	assignment, err := w.service.Assign(ctx, mktusecases.AssignInput{Tenant: w.tenant(),
		ProjectionID: projection.ID, MembershipID: provider.ID, IdempotencyKey: ids.New("idem")})
	if err != nil {
		t.Fatalf("assign: %v", err)
	}

	publisher := &s66FailingPublisher{}
	workerCtx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		(&events.OutboxWorker{Repository: events.NewOutboxRepository(w.pool), Publisher: publisher,
			Metrics: observability.NewMetrics(), Owner: "s66-push", PollInterval: 20 * time.Millisecond,
			Lease: time.Minute}).Run(workerCtx)
	}()
	deadline := time.Now().Add(10 * time.Second)
	failedPush := func() int {
		var n int
		_ = w.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox
			WHERE event_type = 'organization.assignment.created.v1' AND aggregate_id = $1
			  AND published_at IS NULL AND attempts >= 1`, assignment.ID).Scan(&n)
		return n
	}
	// Wait until the failure is durably recorded, not merely attempted.
	for failedPush() == 0 && time.Now().Before(deadline) {
		time.Sleep(20 * time.Millisecond)
	}
	cancel()
	<-done
	if publisher.count() == 0 {
		t.Fatal("the assignment push was never attempted")
	}
	if got := countWhere(t, w.pool, `SELECT count(*) FROM fleet_partner_outbox
		WHERE event_type = 'organization.assignment.created.v1' AND aggregate_id = $1
		  AND published_at IS NULL AND attempts >= 1`, assignment.ID); got != 1 {
		t.Fatalf("failed push record = %d, want 1 unpublished with a recorded attempt", got)
	}

	// The provider reconnects and pulls their pending work.
	providerID := *provider.ProviderID
	items := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
		"/providers/"+providerID+"/assignments", nil), "provider assignment list").items(t)
	if len(items) != 1 || items[0]["assignmentId"] != assignment.ID ||
		items[0]["status"] != mktmodels.AssignmentPendingProviderResponse {
		t.Fatalf("provider pulled %v, want pending assignment %s", items, assignment.ID)
	}
	s66RequireAcceptDecline(t, "pulled assignment", items[0]["allowedActions"])
	responseDeadline, err := time.Parse(time.RFC3339Nano, items[0]["responseDeadline"].(string))
	if err != nil || !responseDeadline.After(time.Now()) {
		t.Fatalf("response deadline %v (%v) must still be open", items[0]["responseDeadline"], err)
	}

	accepted := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodPost,
		"/assignments/"+assignment.ID+"/provider-accept",
		s66Decision(providerID, "s66-010-accept", nil)), "provider accept").object(t)
	if accepted["status"] != mktmodels.AssignmentAccepted {
		t.Fatalf("accept after pull = %v", accepted)
	}
}

// s66CommercialLeaks are commercial keys and the exact commercial values the
// source payload carried (fare 250000, commission 37500, customer phone),
// the numbers matched as JSON values so a random identifier cannot collide.
var s66CommercialLeaks = []string{
	"fare", "price", "commission", "margin", "settlement", "contract", "profit",
	"wallet", "payment", "customerPhone", "contactPhone",
	":250000", ":37500", "+2348000000000", "+2348000000001",
}

func s66RequireNoCommercial(t *testing.T, what string, body string) {
	t.Helper()
	lower := strings.ToLower(body)
	for _, leak := range s66CommercialLeaks {
		if strings.Contains(lower, strings.ToLower(leak)) {
			t.Fatalf("%s leaked %q: %s", what, leak, body)
		}
	}
}

// TestSection66_ASN011_ProviderViewsCarryNoCommercialData: every provider read
// of an offer or assignment, over the real internal routes, is free of
// customer fare, commission, settlement, margin and contract data — even
// though the source payload that created the work carried them.
func TestSection66_ASN011_ProviderViewsCarryNoCommercialData(t *testing.T) {
	w := newS66World(t, "S66 ASN011")
	_, offer, provider := w.openOffer(t, mktmodels.ModeDelegated)
	providerID := *provider.ProviderID
	base := "/providers/" + providerID

	for path, what := range map[string]string{
		base + "/offers":             "offer list",
		base + "/offers/" + offer.ID: "offer detail",
	} {
		r := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet, path, nil), what)
		s66RequireNoCommercial(t, what, string(r.Data))
	}

	decision := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodPost,
		"/marketplace-offers/"+offer.ID+"/provider-accept", s66Decision(providerID, "s66-011-accept", nil)),
		"offer accept")
	s66RequireNoCommercial(t, "offer decision", string(decision.Data))
	assignmentID, _ := decision.object(t)["assignmentId"].(string)

	for path, what := range map[string]string{
		base + "/assignments":                 "assignment list",
		base + "/assignments/" + assignmentID: "assignment detail",
	} {
		r := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet, path, nil), what)
		if !strings.Contains(string(r.Data), assignmentID) {
			t.Fatalf("%s does not show the provider's assignment: %s", what, r.Raw)
		}
		s66RequireNoCommercial(t, what, string(r.Data))
	}
}

// TestSection66_ASN012_SourceCancellationConvergesOfferAndAssignment: the
// source cancels a request (a) while a dispatcher-assigned assignment is
// pending, and (b) after a provider accepted a delegated offer. In both the
// corporate offer and assignment converge to CANCELLED, holds are released,
// the provider is notified through organization.assignment.cancelled.v1 and
// no longer sees any action — and the accepted case never starts execution.
func TestSection66_ASN012_SourceCancellationConvergesOfferAndAssignment(t *testing.T) {
	w := newS66World(t, "S66 ASN012")
	ctx := context.Background()

	cancel := func(projection *mktmodels.RequestProjection) {
		raw, event := sourceEvent(t, s1112Dispatch, ids.New("evt"), mktusecases.EventRequestCancelled,
			"REQUEST", projection.PlatformRequestID, 3,
			map[string]any{"requestId": projection.PlatformRequestID, "status": "cancelled"})
		if result := ingest(t, w.service, raw, event); result.Status != mktusecases.IngestAccepted {
			t.Fatalf("cancelled event = %+v", result)
		}
	}
	converged := func(what string, offerID, assignmentID string, providerID string) {
		t.Helper()
		if current := offerFor(t, w.pool, w.orgs.A.Org, mustProjectionForOffer(t, w.pool, offerID)); current.Status != mktmodels.OfferCancelled {
			t.Fatalf("%s: offer = %s, want CANCELLED", what, current.Status)
		}
		if status := s66Status(t, w.pool, assignmentID); status != mktmodels.AssignmentCancelled {
			t.Fatalf("%s: assignment = %s, want CANCELLED", what, status)
		}
		if held := s66LiveHolds(t, w.pool, assignmentID); held != 0 {
			t.Fatalf("%s: %d holds survive the cancellation", what, held)
		}
		if got := countWhere(t, w.pool, `SELECT count(*) FROM fleet_partner_outbox
			WHERE event_type = 'organization.assignment.cancelled.v1' AND aggregate_id = $1
			  AND payload::text LIKE '%' || $2 || '%'`, assignmentID, providerID); got != 1 {
			t.Fatalf("%s: provider cancellation notices = %d, want 1", what, got)
		}
		view := rowsResponseOK(t, s66Internal(t, w.internal, s66DispatchCall, "", http.MethodGet,
			"/providers/"+providerID+"/assignments/"+assignmentID, nil), what+" provider view").object(t)
		if view["status"] != mktmodels.AssignmentCancelled || len(s66Actions(t, view["allowedActions"])) != 0 {
			t.Fatalf("%s: provider still sees %v", what, view)
		}
	}

	// (a) Pending: the company accepted and assigned; the provider has not answered.
	projectionA, offerA, providerA := w.openOffer(t, mktmodels.ModeCentralized)
	if _, err := w.service.AcceptForOrganization(ctx, w.modes, mktusecases.AcceptForOrganizationInput{
		Tenant: w.tenant(), ProjectionID: projectionA.ID, IdempotencyKey: ids.New("idem")}); err != nil {
		t.Fatalf("dispatcher accept: %v", err)
	}
	pending, err := w.service.Assign(ctx, mktusecases.AssignInput{Tenant: w.tenant(),
		ProjectionID: projectionA.ID, MembershipID: providerA.ID, IdempotencyKey: ids.New("idem")})
	if err != nil {
		t.Fatalf("assign: %v", err)
	}
	cancel(projectionA)
	converged("pending", offerA.ID, pending.ID, *providerA.ProviderID)

	// (b) Accepted: a provider accepted the delegated offer; execution queued.
	projectionB, offerB, providerB := w.openOffer(t, mktmodels.ModeDelegated)
	result, err := w.service.AcceptOffer(ctx, mktusecases.OfferResponseInput{
		Actor:   mktusecases.ProviderActor{ExecutingProviderID: *providerB.ProviderID, SourceService: mktmodels.SourceDispatch},
		OfferID: offerB.ID, ClientResponseID: ids.New("s66-012")})
	if err != nil {
		t.Fatalf("provider offer accept: %v", err)
	}
	cancel(projectionB)
	converged("accepted", offerB.ID, result.Assignment.ID, *providerB.ProviderID)

	// The queued execution start must not create a trip for a dead request.
	run, err := w.service.RunExecutionStart(ctx, mktusecases.ExecutionStartWorkerConfig{})
	if err != nil {
		t.Fatalf("execution start: %v", err)
	}
	if creates, _, trips, _, _ := w.execution.snapshot(); creates != 0 || trips != 0 || run.Confirmed != 0 {
		t.Fatalf("execution after source cancellation: creates=%d trips=%d run=%+v", creates, trips, run)
	}
}

func mustProjectionForOffer(t *testing.T, pool *pgxpool.Pool, offerID string) string {
	t.Helper()
	var projectionID string
	if err := pool.QueryRow(context.Background(), `SELECT request_projection_id
		FROM fleet_partner_organization_request_offers WHERE id = $1`, offerID).Scan(&projectionID); err != nil {
		t.Fatalf("offer projection: %v", err)
	}
	return projectionID
}

// TestSection66_ASN013_ExecutionTimeoutAfterAcceptReconcilesToOneTrip: the
// provider accepts; the source's canonical execution call times out after
// the trip was actually created. The acceptance stands as ONE response, the
// durable operation goes to UNKNOWN_OUTCOME, read-back with the SAME
// idempotency key confirms the existing trip, and no second trip is created —
// not by the worker, not by a retried provider accept.
func TestSection66_ASN013_ExecutionTimeoutAfterAcceptReconcilesToOneTrip(t *testing.T) {
	w := newS66World(t, "S66 ASN013")
	ctx := context.Background()
	w.execution.timeoutFirstCreate = true
	provider := seedProviderMembership(t, w.pool, w.orgs.A.Org, ids.New("s66drv"))
	projection := seedProjection(t, w.pool, w.orgs.A.Org, ids.New("req-s66-013"), mktmodels.ProjectionOrganizationAccepted)
	assignment := seedAssignment(t, w.pool, w.orgs.A.Org, projection.ID, provider, time.Now().Add(time.Hour))
	actor := mktusecases.ProviderActor{ExecutingProviderID: *provider.ProviderID, SourceService: mktmodels.SourceDispatch}

	accepted, err := w.service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor: actor, AssignmentID: assignment.ID, ClientResponseID: "s66-013-accept"})
	if err != nil {
		t.Fatalf("accept: %v", err)
	}
	if accepted.ExecutionStartStatus != mktmodels.ExecutionPending {
		t.Fatalf("executionStartStatus = %s; the durable worker must own the source call", accepted.ExecutionStartStatus)
	}
	if creates, _, _, _, _ := w.execution.snapshot(); creates != 0 {
		t.Fatalf("the acceptance called the source inline %d times", creates)
	}

	first, err := w.service.RunExecutionStart(ctx, mktusecases.ExecutionStartWorkerConfig{})
	if err != nil || first.Unknown != 1 {
		t.Fatalf("first pass = %+v, %v; want one UNKNOWN outcome", first, err)
	}
	operation, err := mktrepos.NewExecutionStartRepository(w.pool).GetByAssignment(ctx, assignment.ID)
	if err != nil || operation.Status != mktmodels.ExecutionStartUnknown || !operation.NeedsReadBack() {
		t.Fatalf("operation after timeout = %+v, %v; want UNKNOWN_OUTCOME needing read-back", operation, err)
	}
	if status := s66Status(t, w.pool, assignment.ID); status != mktmodels.AssignmentExecutionStartPending {
		t.Fatalf("assignment after timeout = %s; it must stay at the execution commit point", status)
	}

	// A retrying provider app replays; it does not create a second command.
	replay, err := w.service.AcceptAssignmentForProvider(ctx, mktusecases.AcceptAssignmentInput{
		Actor: actor, AssignmentID: assignment.ID, ClientResponseID: "s66-013-accept"})
	if err != nil || !replay.Replayed {
		t.Fatalf("provider retry = %+v, %v; want a replay", replay, err)
	}

	if _, err := w.pool.Exec(ctx, `UPDATE fleet_partner_execution_start_operations
		SET next_attempt_at = now() - interval '1 second' WHERE id = $1`, operation.ID); err != nil {
		t.Fatalf("advance backoff: %v", err)
	}
	second, err := w.service.RunExecutionStart(ctx, mktusecases.ExecutionStartWorkerConfig{})
	if err != nil || second.Confirmed != 1 {
		t.Fatalf("read-back pass = %+v, %v; want one confirmed", second, err)
	}
	third, err := w.service.RunExecutionStart(ctx, mktusecases.ExecutionStartWorkerConfig{})
	if err != nil || third.Claimed != 0 {
		t.Fatalf("later pass = %+v, %v; nothing may be re-sent", third, err)
	}

	creates, readBacks, trips, createKeys, readBackKeys := w.execution.snapshot()
	if creates != 1 || trips != 1 || readBacks != 1 {
		t.Fatalf("source saw creates=%d readBacks=%d trips=%d; want 1/1/1", creates, readBacks, trips)
	}
	if createKeys[0] != operation.IdempotencyKey || readBackKeys[0] != operation.IdempotencyKey {
		t.Fatalf("keys create=%v readBack=%v, want both %s", createKeys, readBackKeys, operation.IdempotencyKey)
	}
	stored, err := mktrepos.NewAssignmentRepository(w.pool).GetByID(ctx, w.orgs.A.Org, assignment.ID)
	if err != nil || stored.Status != mktmodels.AssignmentReadyForExecution || stored.SourceExecutionID == nil ||
		*stored.SourceExecutionID != "trip-"+assignment.ID {
		t.Fatalf("assignment after reconciliation = %+v, %v", stored, err)
	}
	if got := s66Responses(t, w.pool, assignment.ID); got != 1 {
		t.Fatalf("responses = %d, want exactly 1", got)
	}
}
