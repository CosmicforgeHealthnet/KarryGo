package orders

// Section 17E usecases.
//
// Creation is customer-driven from an approved quote. Lifecycle transitions are
// vendor-staff-driven and scoped to the acting vendor's own branches. Neither
// path creates a payment operation or moves money.

import (
	"context"
	handoverintegration "cosmicforge/logistics/services/vendor-service/internal/integrations/handover"
	"cosmicforge/logistics/shared/go/customerstanding"
	"errors"
	"fmt"
	"strings"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/taxonomy"
	"cosmicforge/logistics/shared/go/events"
)

// Options configures the order service.
type Options struct {
	Store            *Store
	Quotes           QuoteAuthority
	Scopes           ScopeResolver
	CustomerStanding *customerstanding.Gate

	// Enabled is the deployment capability switch. With it false the service
	// is not built and no route is registered.
	Enabled bool

	Now func() time.Time
}

// ProductionActivator is a narrow post-payment bridge. Production owns the
// operational job and uses the immutable VendorOrder identity; Orders only
// invokes it once payment authority reports HELD.
type ProductionActivator interface {
	ActivateVendorOrderSystem(ctx context.Context, vendorOrderID string) error
}

// ProductionCanceller is the post-lifecycle handoff; Production owns job state
// and retries interrupted handoffs in its recovery pass.
type ProductionCanceller interface {
	CancelVendorOrderSystem(ctx context.Context, vendorOrderID string) error
}

// RestrictedGoodsAuthority revalidates immutable order lines against the
// current platform taxonomy immediately before operational fulfilment begins.
type RestrictedGoodsAuthority interface {
	ValidateOrderForFulfilment(ctx context.Context, order ParentOrder) error
}

type snapshotRestrictedGoodsAuthority struct{}

func (snapshotRestrictedGoodsAuthority) ValidateOrderForFulfilment(_ context.Context, order ParentOrder) error {
	for _, vendorOrder := range order.VendorOrders {
		for _, line := range vendorOrder.Lines {
			decision := taxonomy.EvaluateRestrictedGoods(taxonomy.RestrictedGoodsFacts{Name: line.ItemName})
			if !decision.Allowed {
				return fmt.Errorf("%w: %s (%s)", ErrRestrictedGoods, decision.ReasonCode, decision.PolicyVersion)
			}
		}
	}
	return nil
}

// Service owns Section 17E order orchestration.
type Service struct {
	handover         handoverintegration.Router
	store            *Store
	quotes           QuoteAuthority
	scopes           ScopeResolver
	enabled          bool
	customerStanding *customerstanding.Gate
	now              func() time.Time

	// payments is the Section 17F money authority. It is nil until
	// SetPaymentAuthority wires one, so a deployment without Wallet
	// credentials has a working order service and no payment surface at all.
	payments        PaymentAuthority
	customerEmail   CustomerEmailResolver
	changeQuotes    CommercialChangeQuoteAuthority
	changeCheckout  ReplacementCheckoutSettler
	production      ProductionActivator
	deliveryFunding DeliveryFundingAuthority
	refundSupport   RefundSupportAuthority
	supportCases    CommerceCaseAuthority

	// inventory and missions are the Section 17F fulfilment authorities. Both
	// nil until SetFulfilmentAuthorities wires them, so a deployment without
	// them cannot activate fulfilment rather than failing halfway through it.
	inventory InventoryAuthority
	missions  MissionAuthority

	// reviewers names the customers behind reviews; nil leaves them anonymous.
	reviewers ReviewerDirectory

	// chat reaches communication-service for vendor app chat; nil keeps the
	// chat routes answering "not available".
	chat ChatClient
	// chatRiderName replaces the rider name lookup in tests.
	chatRiderName func(ctx context.Context, businessID string) (string, error)
	// chatBranchName replaces the branch lookup in tests.
	chatBranchName func(ctx context.Context, businessID, branchID string) (string, error)

	// fulfilmentProjection is the operational fulfilment aggregate. Optional:
	// nil means an order activates exactly as it did before the aggregate
	// existed, rather than failing because traceability is unavailable.
	fulfilmentProjection FulfilmentProjection
	// logisticsPlanner defers dispatch to the just-in-time orchestration.
	// Optional: nil is the legacy deployment, which dispatches synchronously
	// during activation exactly as it always has. Whether it is nil is the
	// single thing that decides which path owns mission creation for a
	// fulfilment, so there is never a moment when both do.
	logisticsPlanner LogisticsPlanner
	// customerGrouping publishes the commercial grouping of a purchase to the
	// customer context owner. Optional: nil publishes nothing and changes no
	// fulfilment behaviour.
	customerGrouping CustomerGroupingPublisher
	// physical re-answers a platform mission's vehicle class from the packed
	// load before custody (Karryam V4 §14.6). Nil disables re-evaluation.
	physical           PhysicalLoadEvaluator
	restrictedGoods    RestrictedGoodsAuthority
	abuseLimiter       AbuseLimiter
	supportLimitMax    int
	supportLimitWindow time.Duration
}

type AbuseLimiter interface {
	Allow(context.Context, string, string, int, time.Duration) error
}

func (s *Service) SetSupportCaseRateLimiter(limiter AbuseLimiter, max int, window time.Duration) {
	s.abuseLimiter, s.supportLimitMax, s.supportLimitWindow = limiter, max, window
}

// CustomerGroupingPublisher hands commerce grouping to the customer context
// owner. It carries grouping only - never execution state, a provider or a
// vehicle - and a publish failure never fails fulfilment.
type CustomerGroupingPublisher interface {
	PublishGrouping(ctx context.Context, parentOrderID string, grouping events.MovementGrouping) error
}

// SetCustomerGroupingPublisher wires the commerce grouping publisher.
func (s *Service) SetCustomerGroupingPublisher(publisher CustomerGroupingPublisher) {
	s.customerGrouping = publisher
}

func (s *Service) SetProductionActivator(activator ProductionActivator) { s.production = activator }
func (s *Service) SetRestrictedGoodsAuthority(authority RestrictedGoodsAuthority) {
	s.restrictedGoods = authority
}
func (s *Service) SetRefundSupportAuthority(authority RefundSupportAuthority) {
	s.refundSupport = authority
}

// NewService builds the order service.
func NewService(options Options) (*Service, error) {
	if options.Store == nil || options.Quotes == nil || options.Scopes == nil {
		return nil, ErrDependencyMissing
	}
	now := options.Now
	if now == nil {
		now = time.Now
	}
	return &Service{
		store:            options.Store,
		quotes:           options.Quotes,
		scopes:           options.Scopes,
		enabled:          options.Enabled,
		customerStanding: options.CustomerStanding,
		now:              now,
		restrictedGoods:  snapshotRestrictedGoodsAuthority{},
	}, nil
}

const defaultListLimit = 50

// -----------------------------------------------------------------------------
// Customer surface
// -----------------------------------------------------------------------------

// CreateFromQuote turns one approved quote into one ParentOrder.
//
// The caller supplies the fingerprint it is committing to. A quote whose
// commercial content has moved on produces a different fingerprint, so a client
// can never order an agreement other than the one it displayed.
func (s *Service) CreateFromQuote(
	ctx context.Context, customerID, quoteID, fingerprint string,
) (ParentOrder, bool, error) {
	if !s.enabled {
		return ParentOrder{}, false, ErrDisabled
	}
	customerID = strings.TrimSpace(customerID)
	quoteID = strings.TrimSpace(quoteID)
	fingerprint = strings.TrimSpace(fingerprint)
	if customerID == "" || quoteID == "" || fingerprint == "" {
		return ParentOrder{}, false, NewQuoteNotOrderableFailure("missing_checkout_identity")
	}

	// Read an already committed agreement before consulting mutable standing or
	// quote expiry. This is readback, not permission to create another order.
	if existing, found, err := s.store.existingQuote(ctx, customerID, quoteID, fingerprint); err != nil || found {
		return existing, false, err
	}
	now := s.now().UTC()

	source, err := s.quotes.LoadApprovedQuote(ctx, customerID, quoteID, now)
	if err != nil {
		if errors.Is(err, ErrQuoteNotOrderable) && QuoteNotOrderableReason(err) == "unclassified" {
			return ParentOrder{}, false, NewQuoteNotOrderableFailure("quote_source_invalid")
		}
		return ParentOrder{}, false, err
	}
	if source.QuoteFingerprint != fingerprint {
		return ParentOrder{}, false, ErrFingerprintMismatch
	}
	if source.CustomerID != customerID {
		return ParentOrder{}, false, ErrForbidden
	}

	plan, err := ComputeAllocation(source)
	if err != nil {
		if errors.Is(err, ErrQuoteNotOrderable) {
			return ParentOrder{}, false, NewQuoteNotOrderableFailure("quote_allocation_invalid")
		}
		return ParentOrder{}, false, err
	}

	parent, created, err := s.store.createGuarded(ctx, source, plan, source.Lines, now, s.customerStanding)
	if errors.Is(err, ErrQuoteNotOrderable) {
		if QuoteNotOrderableReason(err) == "unclassified" {
			return ParentOrder{}, false, NewQuoteNotOrderableFailure("order_snapshot_invalid")
		}
		return ParentOrder{}, false, err
	}
	return parent, created, err
}

// GetForCustomer reads one of the customer's own purchases.
func (s *Service) GetForCustomer(
	ctx context.Context, customerID, orderID string,
) (ParentOrder, error) {
	if !s.enabled {
		return ParentOrder{}, ErrDisabled
	}
	return s.store.GetParent(ctx, strings.TrimSpace(customerID), strings.TrimSpace(orderID))
}

// ListForCustomer reads the customer's purchases, newest first.
func (s *Service) ListForCustomer(
	ctx context.Context, customerID string, limit int,
) ([]ParentOrder, error) {
	if !s.enabled {
		return nil, ErrDisabled
	}
	if limit <= 0 || limit > defaultListLimit {
		limit = defaultListLimit
	}
	return s.store.ListParents(ctx, strings.TrimSpace(customerID), limit)
}

// CancelByCustomer withdraws the customer from ONE vendor allocation.
//
// Cancelling one vendor order never touches another vendor's stock, allocation
// or fulfilment state: the sibling orders keep running and the ParentOrder
// reports the mixed outcome honestly.
func (s *Service) CancelByCustomer(
	ctx context.Context, customerID, vendorOrderID, reasonCode string, expectedVersion int64,
) (VendorOrder, ParentOrder, error) {
	if !s.enabled {
		return VendorOrder{}, ParentOrder{}, ErrDisabled
	}
	customerID = strings.TrimSpace(customerID)

	current, err := s.store.GetVendorOrderForCustomer(
		ctx, customerID, strings.TrimSpace(vendorOrderID),
	)
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	// Once the goods have left the vendor, withdrawing is no longer a
	// cancellation. Section 17E refuses rather than inventing a returns flow.
	// The same rule is re-checked under the transaction's lock, so a vendor
	// handing over concurrently cannot be overtaken by this cancellation.
	if !CancellableByCustomer(current.Status) {
		return VendorOrder{}, ParentOrder{}, ErrOrderConflict
	}
	if current.DeliveryResponsibility == DeliveryPlatform && current.LogisticsMissionRef != "" {
		parent, parentErr := s.store.GetParent(ctx, customerID, current.ParentOrderID)
		if parentErr != nil {
			return VendorOrder{}, ParentOrder{}, parentErr
		}
		activeOnMission := 0
		for _, sibling := range parent.VendorOrders {
			if sibling.LogisticsMissionRef == current.LogisticsMissionRef && !sibling.Status.Terminal() {
				activeOnMission++
			}
		}
		if activeOnMission == 1 {
			operationRef := "vfm_" + current.ParentOrderID + "_" + current.LogisticsMissionRef
			// Withdraw the plan first, when there is one.
			//
			// A slot the orchestration still holds has no vehicle behind it,
			// so cancelling it costs nothing and must not be reported to an
			// authority that was never asked. Only if the plan is already
			// committed -- or there never was one -- does the authority's own
			// cancellation contract apply. Doing these in the other order
			// would ask an authority to cancel a mission it has never heard
			// of, and a refusal there would block a cancellation the customer
			// is entitled to.
			withdrawn := false
			if s.JITPlanningEnabled() {
				withdrawn, err = s.logisticsPlanner.CancelMissionPlan(
					ctx, operationRef, strings.TrimSpace(reasonCode))
				if err != nil {
					return VendorOrder{}, ParentOrder{}, err
				}
			}
			if !withdrawn {
				if cancellation, ok := s.missions.(MissionCancellationAuthority); ok {
					if err = cancellation.CancelMission(ctx, operationRef, strings.TrimSpace(reasonCode)); err != nil {
						return VendorOrder{}, ParentOrder{}, err
					}
				}
			}
		}
	}

	moved, parent, err := s.store.Transition(ctx, TransitionRequest{
		VendorOrderID:              current.ID,
		ExpectedVersion:            expectedVersion,
		Transition:                 TransitionCancel,
		CancelledBy:                CancelByCustomer,
		ReasonCode:                 strings.TrimSpace(reasonCode),
		ActorType:                  "CUSTOMER",
		ActorRef:                   customerID,
		CustomerID:                 customerID,
		RequireCustomerCancellable: true,
	}, s.now().UTC())
	if err != nil {
		return moved, parent, err
	}
	return s.afterTransition(ctx, moved, parent, current.Status)
}

// afterTransition finalizes stock for an allocation that just went terminal.
//
// A failure here is deliberately NOT surfaced as a failed transition: the
// transition itself is committed and correct, and the stock move is retried by
// the recovery sweep. Reporting a failure would tell a caller its cancellation
// did not happen when it did.
func (s *Service) afterTransition(
	ctx context.Context, moved VendorOrder, parent ParentOrder, previousStatus VendorStatus,
) (VendorOrder, ParentOrder, error) {
	if !moved.Status.Terminal() {
		return moved, parent, nil
	}
	if moved.Status == VendorStatusCancelled || moved.Status == VendorStatusRejected {
		if production, ok := s.production.(ProductionCanceller); ok {
			_ = production.CancelVendorOrderSystem(ctx, moved.ID)
		}
	}
	// Cancellation/rejection is terminal for every open case on this vendor
	// allocation; timeout workers must not resurrect customer decisions.
	_ = s.store.CancelSubstitutionCases(ctx, moved.ID, s.now().UTC())
	_ = s.FinalizeInventoryFor(ctx, moved)
	// Money movement is deliberately after the lifecycle commit. A crash or
	// unavailable Wallet leaves the terminal vendor order durable; the payment
	// recovery sweep retries the exact isolated leg without blocking siblings.
	_ = s.settleOrRefundTerminalLeg(ctx, moved, previousStatus)
	return moved, parent, nil
}

// -----------------------------------------------------------------------------
// Vendor surface
// -----------------------------------------------------------------------------

// authorize resolves the acting staff member's reach for one permission.
func (s *Service) authorize(
	ctx context.Context, actor Actor, permission string,
) (Scope, error) {
	if !s.enabled {
		return Scope{}, ErrDisabled
	}
	if actor.StaffID == "" || actor.VendorID == "" {
		return Scope{}, ErrForbidden
	}
	scope, err := s.scopes.ResolveScope(ctx, actor.StaffID, permission)
	if err != nil {
		return Scope{}, err
	}
	if scope.Empty() {
		return Scope{}, ErrForbidden
	}
	return scope, nil
}

// ListForVendor reads the acting vendor's own order queue.
func (s *Service) ListForVendor(
	ctx context.Context, actor Actor, filter VendorQueueFilter,
) ([]VendorOrder, error) {
	scope, prepareOnly, err := s.authorizeOrRead(ctx, actor, PermOrdersRead)
	if err != nil {
		return nil, err
	}
	// A branch filter outside the actor's scope is a forbidden request, not a
	// silently empty page: an empty page would still confirm the branch exists.
	if filter.BranchID != "" && !scope.Covers(filter.BranchID) {
		return nil, ErrForbidden
	}
	if filter.Limit <= 0 || filter.Limit > defaultListLimit {
		filter.Limit = defaultListLimit
	}
	orders, err := s.store.ListVendorOrders(ctx, actor.VendorID, scope, filter)
	if err != nil {
		return nil, err
	}
	s.attachVendorContext(ctx, orders)
	if prepareOnly {
		for i := range orders {
			prepareView(&orders[i])
		}
	}
	return orders, nil
}

// GetForVendor reads one of the acting vendor's own allocations.
func (s *Service) GetForVendor(
	ctx context.Context, actor Actor, vendorOrderID string,
) (VendorOrder, error) {
	scope, prepareOnly, err := s.authorizeOrRead(ctx, actor, PermOrdersRead)
	if err != nil {
		return VendorOrder{}, err
	}
	order, err := s.store.GetVendorOrderForVendor(
		ctx, actor.VendorID, strings.TrimSpace(vendorOrderID),
	)
	if err != nil {
		return VendorOrder{}, err
	}
	// A branch-scoped actor reading outside its branches gets not-found, so a
	// probe cannot map which branches hold orders.
	if !scope.Covers(order.BranchID) {
		return VendorOrder{}, ErrOrderNotFound
	}
	s.attachShopDelivery(ctx, &order)
	order.DeliveryETA, err = s.store.GetCurrentDeliveryETAForVendorOrder(ctx, actor.VendorID, order.ID)
	if err != nil {
		return VendorOrder{}, err
	}
	orders := []VendorOrder{order}
	s.attachVendorContext(ctx, orders)
	order = orders[0]
	// One order open: worth a lookup for the customer's public photo. A
	// failed lookup only costs the photo.
	if s.reviewers != nil && order.CustomerID != "" {
		if name, photo, lookupErr := s.reviewers.Reviewer(ctx, order.CustomerID); lookupErr == nil {
			order.CustomerPhotoURL = photo
			if order.CustomerFirstName == "" {
				order.CustomerFirstName = name
			}
		}
	}
	if prepareOnly {
		prepareView(&order)
	}
	return order, nil
}

// Advance applies one vendor lifecycle command to one VendorOrder.
func (s *Service) Advance(
	ctx context.Context,
	actor Actor,
	vendorOrderID string,
	transition Transition,
	reasonCode string,
	expectedVersion int64,
) (VendorOrder, ParentOrder, error) {
	order, parent, err := s.advance(ctx, actor, vendorOrderID, transition, reasonCode, expectedVersion)
	if err == nil {
		s.notifyOrderProgress(order.ID)
	}
	return order, parent, err
}

func (s *Service) advance(
	ctx context.Context,
	actor Actor,
	vendorOrderID string,
	transition Transition,
	reasonCode string,
	expectedVersion int64,
) (VendorOrder, ParentOrder, error) {
	scope, prepareOnly, err := s.authorizeOrRead(ctx, actor, PermOrdersManage)
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	// Someone who only prepares may move an order through cooking or
	// picking, never accept, cancel, hand over or complete it.
	if prepareOnly && !prepareTransitions[transition] {
		return VendorOrder{}, ParentOrder{}, ErrForbidden
	}

	current, err := s.store.GetVendorOrderForVendor(
		ctx, actor.VendorID, strings.TrimSpace(vendorOrderID),
	)
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	if !scope.Covers(current.BranchID) {
		return VendorOrder{}, ParentOrder{}, ErrOrderNotFound
	}
	if (transition == TransitionAccept || transition == TransitionPreparing) &&
		!ScheduledOrderStartable(current, s.now()) {
		return VendorOrder{}, ParentOrder{}, ErrScheduledNotYet
	}

	// A delivery the shop marked done itself is completed (and paid) only once
	// the customer confirms it, or by itself after the confirm window.
	if transition == TransitionComplete && current.DeliveryResponsibility == DeliveryVendorOwn {
		blocked, blockErr := s.shopDeliveryBlocksCompletion(ctx, current.ID)
		if blockErr != nil {
			return VendorOrder{}, ParentOrder{}, blockErr
		}
		if blocked {
			return VendorOrder{}, ParentOrder{}, ErrDeliveryAwaitingCustomer
		}
	}

	// Only the canonical rider workflow may project a vendor-owned delivery
	// after receiver verification. The generic vendor action carries no code.
	if current.DeliveryResponsibility == DeliveryVendorOwn &&
		(transition == TransitionDelivered || transition == TransitionDeliver) {
		return VendorOrder{}, ParentOrder{}, ErrDeliveryVerificationRequired
	}

	request := TransitionRequest{
		VendorOrderID:   current.ID,
		ExpectedVersion: expectedVersion,
		Transition:      transition,
		ReasonCode:      strings.TrimSpace(reasonCode),
		ActorType:       "VENDOR_STAFF",
		ActorRef:        actor.StaffID,
		BusinessID:      actor.VendorID,
	}
	if transition == TransitionCancel {
		request.CancelledBy = CancelByVendor
	}
	// Under just-in-time pickup the rider is booked from predicted readiness,
	// so cooking must not wait for one.
	if (transition == TransitionAccept || transition == TransitionPreparing) && !s.JITPlanningEnabled() {
		request.RequireAssignedProvider = true
	}
	if transition == TransitionPack {
		proposals, readErr := s.store.approvedSubstitutionsForOrder(ctx, current.ID)
		if readErr != nil {
			return VendorOrder{}, ParentOrder{}, readErr
		}
		for _, proposal := range proposals {
			if stockErr := s.applySubstitutionInventory(ctx, proposal); stockErr != nil {
				return VendorOrder{}, ParentOrder{}, stockErr
			}
		}
		// The packed/measured/substituted load is re-answered BEFORE the pack
		// transition releases it for pickup: an unsafe vehicle class is never
		// handed the goods (Karryam V4 §14.6).
		if _, err = s.ReevaluatePhysicalLoad(ctx, current.ParentOrderID, current.ID); err != nil {
			return VendorOrder{}, ParentOrder{}, err
		}
	}

	moved, parent, err := s.store.Transition(ctx, request, s.now().UTC())
	if err != nil {
		return moved, parent, err
	}
	return s.afterTransition(ctx, moved, parent, current.Status)
}
