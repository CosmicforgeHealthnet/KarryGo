package orders

// Customer projections of substitution and commercial-change evidence.
//
// The stored structs carry idempotency keys, correlation refs, policy and
// quality snapshots and owner ids that exist for the vendor and for recovery.
// Customer routes serialize these explicit allowlists instead; vendor staff
// routes keep serializing the stored structs.

import (
	"context"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/vendor-service/internal/platform/customermedia"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/httpx"
)

type CustomerSubstitutionCase struct {
	ID                  string     `json:"id"`
	CaseID              string     `json:"case_id"`
	ParentOrderID       string     `json:"parent_order_id"`
	VendorOrderID       string     `json:"vendor_order_id"`
	OrderLineID         string     `json:"order_line_id"`
	UnavailableQuantity int64      `json:"unavailable_quantity"`
	State               string     `json:"state"`
	Reason              string     `json:"reason"`
	DeadlineAt          *time.Time `json:"deadline_at"`
	FallbackPolicy      string     `json:"fallback_policy"`
	Version             int64      `json:"version"`
	CreatedAt           time.Time  `json:"created_at"`
	UpdatedAt           time.Time  `json:"updated_at"`
	ResolvedAt          *time.Time `json:"resolved_at"`
	ProposalIDs         []string   `json:"proposal_ids"`
}

type CustomerReplacement struct {
	ProductName  string `json:"product_name"`
	VariantName  string `json:"variant_name"`
	Brand        string `json:"brand"`
	SellUnitName string `json:"sell_unit_name"`
	PriceMinor   int64  `json:"price_minor"`
}

type CustomerSubstitutionProposal struct {
	ID                   string              `json:"id"`
	ProposalID           string              `json:"proposal_id"`
	CaseID               string              `json:"case_id"`
	VendorOrderID        string              `json:"vendor_order_id"`
	OrderLineID          string              `json:"order_line_id"`
	ProposedQuantity     int64               `json:"proposed_quantity"`
	ProposedPriceMinor   int64               `json:"proposed_price_minor"`
	PriceDifferenceMinor int64               `json:"price_difference_minor"`
	Reason               string              `json:"reason"`
	Status               string              `json:"status"`
	ExpiresAt            *time.Time          `json:"expires_at"`
	Version              int64               `json:"version"`
	Replacement          CustomerReplacement `json:"replacement"`
	ReplacementName      string              `json:"replacement_name"`
	ImageURLs            []string            `json:"image_urls"`
}

type CustomerReplacementQuote struct {
	QuoteID            string          `json:"quote_id"`
	QuoteFingerprint   string          `json:"quote_fingerprint"`
	TotalMinor         int64           `json:"total_minor"`
	FinalPayableMinor  int64           `json:"final_payable_minor"`
	MaxAuthorizedMinor int64           `json:"max_authorized_minor"`
	SelectedMode       string          `json:"selected_mode"`
	SelectedFulfilment string          `json:"selected_fulfilment_mode"`
	Address            AddressSnapshot `json:"address"`
	AddressSnapshot    AddressSnapshot `json:"address_snapshot"`
	Currency           string          `json:"currency"`
	ExpiresAt          time.Time       `json:"expires_at"`
}

// CustomerCommercialChange shadows the stored replacement_quote (which
// serializes with Go field names) with the customer allowlist. encoding/json
// prefers the shallower field, so every other change field is unchanged.
type CustomerCommercialChange struct {
	CommercialChange
	ReplacementQuote CustomerReplacementQuote `json:"replacement_quote"`
}

func customerCommercialChange(change CommercialChange) CustomerCommercialChange {
	q := change.ReplacementQuote
	return CustomerCommercialChange{CommercialChange: change, ReplacementQuote: CustomerReplacementQuote{
		QuoteID: q.ID, QuoteFingerprint: q.Fingerprint, TotalMinor: q.TotalMinor, FinalPayableMinor: q.TotalMinor,
		MaxAuthorizedMinor: q.MaxAuthorizedMinor, SelectedMode: q.SelectedMode, SelectedFulfilment: q.SelectedMode,
		Address: q.Address, AddressSnapshot: q.Address, Currency: q.Currency, ExpiresAt: q.ExpiresAt,
	}}
}

func customerCaseView(c SubstitutionCase, proposalIDs []string) CustomerSubstitutionCase {
	if proposalIDs == nil {
		proposalIDs = []string{}
	}
	return CustomerSubstitutionCase{
		ID: c.ID, CaseID: c.ID, ParentOrderID: c.ParentOrderID, VendorOrderID: c.VendorOrderID, OrderLineID: c.OrderLineID,
		UnavailableQuantity: c.UnavailableQuantity, State: string(c.State), Reason: c.Reason,
		DeadlineAt: c.DeadlineAt, FallbackPolicy: string(c.FallbackPolicy), Version: c.Version,
		CreatedAt: c.CreatedAt, UpdatedAt: c.UpdatedAt, ResolvedAt: c.ResolvedAt, ProposalIDs: proposalIDs,
	}
}

func customerProposalView(p SubstitutionProposal, mediaRefs []string) CustomerSubstitutionProposal {
	var replacement CustomerReplacement
	if len(p.ReplacementSnapshot) > 0 {
		_ = json.Unmarshal(p.ReplacementSnapshot, &replacement)
	}
	return CustomerSubstitutionProposal{
		ID: p.ID, ProposalID: p.ID, CaseID: p.CaseID, VendorOrderID: p.VendorOrderID, OrderLineID: p.OrderLineID,
		ProposedQuantity: p.ProposedQuantity, ProposedPriceMinor: p.ProposedPriceMinor,
		PriceDifferenceMinor: p.PriceDifferenceMinor, Reason: p.Reason, Status: string(p.Status),
		ExpiresAt: p.ExpiresAt, Version: p.Version, Replacement: replacement,
		ReplacementName: strings.TrimSpace(strings.TrimSpace(replacement.ProductName + " " + replacement.VariantName)),
		ImageURLs:       customermedia.URLs(mediaRefs),
	}
}

const customerProposalColumns = `id,parent_order_id,vendor_order_id,order_line_id,customer_id,business_id,branch_id,proposed_item_ref,proposed_variant_ref,proposed_catalogue_ref,replacement_snapshot,proposed_quantity,proposed_price_minor,price_difference_minor,reason,expires_at,status,response_ref,version,created_at,responded_at,updated_at,COALESCE(case_id,'')`

func (s *Store) listCustomerProposals(ctx context.Context, where string, args ...any) ([]SubstitutionProposal, error) {
	if s == nil || s.db == nil {
		return nil, ErrDependencyMissing
	}
	rows, err := s.db.Query(ctx, `SELECT `+customerProposalColumns+` FROM commerce_substitution_proposals WHERE `+where+` ORDER BY created_at,id LIMIT 100`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]SubstitutionProposal, 0)
	for rows.Next() {
		p, scanErr := scanSubstitution(rows)
		if scanErr != nil {
			return nil, scanErr
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// ListCaseProposalsForCustomer returns every proposal on one of the customer's cases.
func (s *Store) ListCaseProposalsForCustomer(ctx context.Context, customerID, caseID string) ([]SubstitutionProposal, error) {
	if _, err := s.GetSubstitutionCaseForCustomer(ctx, customerID, caseID); err != nil {
		return nil, err
	}
	return s.listCustomerProposals(ctx, `customer_id=$1 AND case_id=$2`, customerID, caseID)
}

// ListPendingOrderProposalsForCustomer returns the proposals awaiting this
// customer's decision on one of their own purchases.
func (s *Store) ListPendingOrderProposalsForCustomer(ctx context.Context, customerID, orderID string) ([]SubstitutionProposal, error) {
	if s == nil || s.db == nil {
		return nil, ErrDependencyMissing
	}
	var exists bool
	if err := s.db.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM commerce_parent_orders WHERE id=$1 AND customer_id=$2)`, orderID, customerID).Scan(&exists); err != nil {
		return nil, err
	}
	if !exists {
		return nil, ErrOrderNotFound
	}
	return s.listCustomerProposals(ctx, `customer_id=$1 AND parent_order_id=$2 AND status='PENDING'`, customerID, orderID)
}

// proposalIDsByCase maps each of the customer's cases onto its proposal ids.
func (s *Store) proposalIDsByCase(ctx context.Context, customerID string, caseIDs []string) (map[string][]string, error) {
	out := make(map[string][]string, len(caseIDs))
	if len(caseIDs) == 0 {
		return out, nil
	}
	rows, err := s.db.Query(ctx, `SELECT case_id,id FROM commerce_substitution_proposals WHERE customer_id=$1 AND case_id=ANY($2) ORDER BY created_at,id`, customerID, caseIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var caseID, id string
		if err = rows.Scan(&caseID, &id); err != nil {
			return nil, err
		}
		out[caseID] = append(out[caseID], id)
	}
	return out, rows.Err()
}

// proposalMedia reads the catalogue images of each proposed replacement,
// scoped to the proposal's own business.
func (s *Store) proposalMedia(ctx context.Context, proposals []SubstitutionProposal) (map[string][]string, error) {
	out := make(map[string][]string, len(proposals))
	items := make([]string, 0, len(proposals))
	for _, p := range proposals {
		if p.ProposedItemRef != "" {
			items = append(items, p.ProposedItemRef)
		}
	}
	if len(items) == 0 {
		return out, nil
	}
	rows, err := s.db.Query(ctx, `SELECT owner,business_id,media_ref FROM (
		SELECT item_id AS owner,business_id,media_ref,position FROM food_item_media WHERE item_id=ANY($1)
		UNION ALL
		SELECT product_id,business_id,media_ref,position FROM shop_product_media WHERE product_id=ANY($1)) m
		ORDER BY owner,position,media_ref`, items)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var owner, business, ref string
		if err = rows.Scan(&owner, &business, &ref); err != nil {
			return nil, err
		}
		out[business+"|"+owner] = append(out[business+"|"+owner], ref)
	}
	return out, rows.Err()
}

func (h *Handler) customerProposalViews(ctx context.Context, proposals []SubstitutionProposal) ([]CustomerSubstitutionProposal, error) {
	media, err := h.service.store.proposalMedia(ctx, proposals)
	if err != nil {
		return nil, err
	}
	out := make([]CustomerSubstitutionProposal, 0, len(proposals))
	for _, p := range proposals {
		out = append(out, customerProposalView(p, media[p.BusinessID+"|"+p.ProposedItemRef]))
	}
	return out, nil
}

func (h *Handler) customerCaseViews(ctx context.Context, customerID string, cases []SubstitutionCase) ([]CustomerSubstitutionCase, error) {
	ids := make([]string, 0, len(cases))
	for _, c := range cases {
		ids = append(ids, c.ID)
	}
	proposals, err := h.service.store.proposalIDsByCase(ctx, customerID, ids)
	if err != nil {
		return nil, err
	}
	out := make([]CustomerSubstitutionCase, 0, len(cases))
	for _, c := range cases {
		out = append(out, customerCaseView(c, proposals[c.ID]))
	}
	return out, nil
}

func (h *Handler) respondCustomerCase(c *gin.Context, customerID, caseID string) {
	caseEvidence, err := h.service.store.GetSubstitutionCaseForCustomer(c.Request.Context(), customerID, caseID)
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	views, err := h.customerCaseViews(c.Request.Context(), customerID, []SubstitutionCase{caseEvidence})
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	c.Header("ETag", strconv.FormatInt(caseEvidence.Version, 10))
	c.JSON(http.StatusOK, gin.H{"success": true, "data": views[0]})
}

func (h *Handler) respondCustomerProposal(c *gin.Context, p SubstitutionProposal) {
	views, err := h.customerProposalViews(c.Request.Context(), []SubstitutionProposal{p})
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	c.Header("ETag", strconv.FormatInt(p.Version, 10))
	c.JSON(http.StatusOK, gin.H{"success": true, "data": views[0]})
}

func (h *Handler) respondCustomerProposals(c *gin.Context, proposals []SubstitutionProposal, err error) {
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	views, err := h.customerProposalViews(c.Request.Context(), proposals)
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"proposals": views}})
}

func (h *Handler) listCaseProposals(c *gin.Context) {
	customerID, ok := customerSubject(c)
	if !ok {
		return
	}
	proposals, err := h.service.store.ListCaseProposalsForCustomer(c.Request.Context(), customerID, c.Param("caseId"))
	h.respondCustomerProposals(c, proposals, err)
}

func (h *Handler) listOrderSubstitutions(c *gin.Context) {
	customerID, ok := customerSubject(c)
	if !ok {
		return
	}
	proposals, err := h.service.store.ListPendingOrderProposalsForCustomer(c.Request.Context(), customerID, c.Param("orderId"))
	h.respondCustomerProposals(c, proposals, err)
}

// Customer delivery progress.
//
// A platform delivery is executed by Dispatch, which reports its facts
// (mission created, rider assigned, arrived, picked up, delivered, failed)
// through its outbox. Each fact is already recorded verbatim, per vendor
// order, in commerce_logistics_order_events. The customer view below is a
// projection of those recorded facts: Vendor holds no rider data of its own
// and the customer sees only what Dispatch chose to share (first name, a
// masked contact and the vehicle), and only while the delivery is active.

// Customer delivery statuses, in the order a delivery moves through them.
const (
	DeliverySearching = "searching"
	DeliveryAssigned  = "assigned"
	DeliveryAtPickup  = "at_pickup"
	DeliveryPickedUp  = "picked_up"
	DeliveryDelivered = "delivered"
	DeliveryFailed    = "failed"
	DeliveryReturning = "returning"
	DeliveryReturned  = "returned"
)

// CustomerDelivery is one vendor order's delivery progress.
type CustomerDelivery struct {
	Status            string         `json:"status"`
	Rider             *CustomerRider `json:"rider,omitempty"`
	AssignedAt        *time.Time     `json:"assigned_at,omitempty"`
	ArrivedAtPickupAt *time.Time     `json:"arrived_at_pickup_at,omitempty"`
	PickedUpAt        *time.Time     `json:"picked_up_at,omitempty"`
	DeliveredAt       *time.Time     `json:"delivered_at,omitempty"`
	FailedAt          *time.Time     `json:"failed_at,omitempty"`
	UpdatedAt         *time.Time     `json:"updated_at,omitempty"`
	// ChatReference names the customer's chat with the current rider, set
	// only while the rider is shown.
	ChatReference string `json:"chat_reference,omitempty"`
	// MissionRef is the delivery mission the customer's app resolves for the
	// live map and the delivery code.
	MissionRef string `json:"mission_ref,omitempty"`
	// RiderLocation is where a vendor's own rider is, shared only while they
	// carry the order and their app has reported recently.
	RiderLocation *CustomerRiderLocation `json:"rider_location,omitempty"`
	// Destination is the drop-off the vendor's own rider is heading to.
	Destination *CustomerMapPoint `json:"destination,omitempty"`
}

// CustomerMapPoint is a position on the customer's map.
type CustomerMapPoint struct {
	Latitude  float64 `json:"latitude"`
	Longitude float64 `json:"longitude"`
}

// CustomerRiderLocation is a vendor rider's last reported position.
type CustomerRiderLocation struct {
	CustomerMapPoint
	Heading    *float64  `json:"heading,omitempty"`
	RecordedAt time.Time `json:"recorded_at"`
}

// riderLocationFresh: an older position is hidden rather than shown as live.
const riderLocationFresh = 3 * time.Minute

// CustomerRider is the limited rider view shared while a delivery is active.
type CustomerRider struct {
	FirstName     string `json:"first_name"`
	ContactMasked string `json:"contact_masked,omitempty"`
	Vehicle       string `json:"vehicle,omitempty"`
	// PhotoURL is Dispatch's signed rider photo path, when the rider has one.
	PhotoURL string `json:"photo_url,omitempty"`
}

type deliveryFact struct {
	EventType  string
	MissionRef string
	OccurredAt time.Time
	Payload    json.RawMessage
}

type deliveryRiderPayload struct {
	State         string `json:"state"`
	FirstName     string `json:"providerFirstName"`
	ContactMasked string `json:"providerContactMasked"`
	Vehicle       string `json:"vehicleLabel"`
	PhotoURL      string `json:"providerPhotoUrl"`
}

// riderPhotoPath keeps only Dispatch's own signed chat-photo path; anything
// else in an event payload is dropped rather than shown.
func riderPhotoPath(link string) string {
	link = strings.TrimSpace(link)
	// One unbroken token: no spaces, tabs or line breaks inside.
	if strings.HasPrefix(link, "/api/v1/dispatch/chat-photos/") && len(strings.Fields(link)) == 1 {
		return link
	}
	return ""
}

func deliveryRank(status string) int {
	switch status {
	case DeliverySearching:
		return 1
	case DeliveryAssigned:
		return 2
	case DeliveryAtPickup:
		return 3
	case DeliveryPickedUp:
		return 4
	case DeliveryDelivered, DeliveryFailed:
		return 5
	}
	return 0
}

// deriveCustomerDelivery folds the recorded authority facts into the
// customer view. Facts never walk the delivery backwards except a rider
// replacement before pickup, which genuinely puts the order back to
// "searching". A non-platform allocation has no delivery block.
func deriveCustomerDelivery(order VendorOrder, facts []deliveryFact) *CustomerDelivery {
	if order.DeliveryResponsibility != DeliveryPlatform || len(facts) == 0 {
		return nil
	}
	view := &CustomerDelivery{}
	var rider *CustomerRider
	var mission string
	at := func(t time.Time) *time.Time { value := t.UTC(); return &value }
	advance := func(status string) bool {
		if deliveryRank(status) > deliveryRank(view.Status) {
			view.Status = status
			return true
		}
		return false
	}
	for _, fact := range facts {
		var payload deliveryRiderPayload
		_ = json.Unmarshal(fact.Payload, &payload)
		known := true
		if m := strings.TrimSpace(fact.MissionRef); m != "" {
			mission = m
		}
		switch strings.ToUpper(strings.TrimSpace(fact.EventType)) {
		case "MISSION_CREATED":
			advance(DeliverySearching)
		case "PROVIDER_ASSIGNED":
			if advance(DeliveryAssigned) || view.Status == DeliveryAssigned {
				view.AssignedAt = at(fact.OccurredAt)
			}
			if payload.FirstName != "" {
				rider = &CustomerRider{FirstName: payload.FirstName, ContactMasked: payload.ContactMasked, Vehicle: payload.Vehicle, PhotoURL: riderPhotoPath(payload.PhotoURL)}
			}
		case "PROVIDER_REASSIGNED":
			if payload.FirstName != "" {
				// A replacement rider has taken over.
				rider = &CustomerRider{FirstName: payload.FirstName, ContactMasked: payload.ContactMasked, Vehicle: payload.Vehicle, PhotoURL: riderPhotoPath(payload.PhotoURL)}
				advance(DeliveryAssigned)
			} else if deliveryRank(view.Status) < deliveryRank(DeliveryPickedUp) {
				// The rider dropped out before pickup: the search starts over.
				view.Status, rider, view.AssignedAt, view.ArrivedAtPickupAt = DeliverySearching, nil, nil, nil
			}
		case "PROVIDER_ARRIVED":
			if advance(DeliveryAtPickup) {
				view.ArrivedAtPickupAt = at(fact.OccurredAt)
			}
		case "PICKED_UP", "DELIVERING":
			if advance(DeliveryPickedUp) {
				view.PickedUpAt = at(fact.OccurredAt)
			}
		case "DELIVERED":
			if view.Status != DeliveryDelivered {
				view.Status = DeliveryDelivered
				view.DeliveredAt = at(fact.OccurredAt)
			}
		case "DELIVERY_FAILED", "RETURNING":
			if view.Status != DeliveryDelivered && view.Status != DeliveryFailed {
				view.Status = DeliveryFailed
				view.FailedAt = at(fact.OccurredAt)
			}
		default:
			known = false
		}
		if known {
			view.UpdatedAt = at(fact.OccurredAt)
		}
	}
	// The vendor order is the commercial record: once it says delivered the
	// delivery is complete even if the closing authority fact is still in
	// flight.
	if (order.Status == VendorStatusDelivered || order.Status == VendorStatusCompleted) && view.Status != DeliveryDelivered {
		view.Status = DeliveryDelivered
	}
	if view.Status == "" {
		return nil
	}
	view.MissionRef = mission
	active := view.Status == DeliveryAssigned || view.Status == DeliveryAtPickup || view.Status == DeliveryPickedUp
	if active && !order.Status.Terminal() && rider != nil {
		view.Rider = rider
		if mission != "" {
			// Same reference platform_rider_chat.go opens the chat under.
			view.ChatReference = "dsp-" + mission
		}
	}
	return view
}

// customerDeliveryFacts reads the recorded authority facts for these vendor
// orders, oldest first.
func (s *Store) customerDeliveryFacts(ctx context.Context, vendorOrderIDs []string) (map[string][]deliveryFact, error) {
	out := map[string][]deliveryFact{}
	if s == nil || s.db == nil || len(vendorOrderIDs) == 0 {
		return out, nil
	}
	rows, err := s.db.Query(ctx, `SELECT vendor_order_id,event_type,COALESCE(mission_ref,''),occurred_at,COALESCE(payload,'{}'::jsonb)
		  FROM commerce_logistics_order_events
		 WHERE vendor_order_id=ANY($1)
		 ORDER BY occurred_at,source_version,received_at,id`, vendorOrderIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var vendorOrderID string
		var fact deliveryFact
		if err = rows.Scan(&vendorOrderID, &fact.EventType, &fact.MissionRef, &fact.OccurredAt, &fact.Payload); err != nil {
			return nil, err
		}
		out[vendorOrderID] = append(out[vendorOrderID], fact)
	}
	return out, rows.Err()
}

// attachCustomerDelivery adds each platform vendor order's delivery progress
// to customer order reads. A read-model fault never fails the order read: the
// order is returned without the block and the app falls back to statuses.
func (s *Service) attachCustomerDelivery(ctx context.Context, parents ...*ParentOrder) {
	if s == nil || s.store == nil {
		return
	}
	var all []*VendorOrder
	for _, parent := range parents {
		for index := range parent.VendorOrders {
			all = append(all, &parent.VendorOrders[index])
		}
	}
	s.attachShopDelivery(ctx, all...)
	var ids, ownIDs []string
	for _, parent := range parents {
		for _, vendorOrder := range parent.VendorOrders {
			switch vendorOrder.DeliveryResponsibility {
			case DeliveryPlatform:
				ids = append(ids, vendorOrder.ID)
			case DeliveryVendorOwn:
				if !vendorOrder.Status.Terminal() {
					ownIDs = append(ownIDs, vendorOrder.ID)
				}
			}
		}
	}
	// A read-model fault leaves the order without the block, as below.
	if own, err := s.store.ownRiderDeliveries(ctx, ownIDs); err == nil {
		for _, parent := range parents {
			for index := range parent.VendorOrders {
				if view, ok := own[parent.VendorOrders[index].ID]; ok {
					parent.VendorOrders[index].Delivery = view
				}
			}
		}
	}
	if len(ids) == 0 {
		return
	}
	facts, err := s.store.customerDeliveryFacts(ctx, ids)
	if err != nil {
		return
	}
	for _, parent := range parents {
		for index := range parent.VendorOrders {
			vendorOrder := &parent.VendorOrders[index]
			if vendorOrder.DeliveryResponsibility != DeliveryPlatform {
				continue
			}
			vendorOrder.Delivery = deriveCustomerDelivery(*vendorOrder, facts[vendorOrder.ID])
		}
	}
}

// ownRiderDeliveries is the customer view of deliveries a vendor runs with
// its own rider: who is coming (named by the business, as staff records hold
// no names) and the chat with them. Only while a rider is assigned and the
// parcel is on its way. Return progress remains visible after rider contact
// closes. The latest assigned mission wins when a branch splits an order.
func (s *Store) ownRiderDeliveries(ctx context.Context, vendorOrderIDs []string) (map[string]*CustomerDelivery, error) {
	out := map[string]*CustomerDelivery{}
	if s == nil || s.db == nil || len(vendorOrderIDs) == 0 {
		return out, nil
	}
	rows, err := s.db.Query(ctx, `SELECT DISTINCT ON (v.id) v.id, m.id, CASE WHEN m.status IN ('RETURN_REQUIRED','RETURNED') THEN COALESCE(rt.stage,m.status) ELSE m.status END, m.assigned_at, m.updated_at,
		       COALESCE(NULLIF(br.display_name,''), b.display_name, ''),
		       p.latitude, p.longitude, p.heading, p.recorded_at, d.latitude, d.longitude,
		       COALESCE(rs.display_name, '')
		  FROM commerce_vendor_orders v
		  JOIN commerce_fulfilment_groups g ON g.parent_order_id = v.parent_order_id
		  JOIN commerce_vendor_missions m ON m.group_id = g.id AND m.branch_id = v.branch_id
		  LEFT JOIN commerce_vendor_mission_runtime rt ON rt.vendor_mission_id = m.id
		  LEFT JOIN vendor_branches b ON b.id = m.branch_id AND b.business_id = m.business_id
		  LEFT JOIN vendor_brands br ON br.id = b.brand_id AND br.business_id = m.business_id
		  LEFT JOIN commerce_vendor_rider_positions p ON p.vendor_mission_id = m.id
		  LEFT JOIN vendor_staff rs ON rs.id = m.assigned_staff_id AND rs.vendor_id = m.business_id
		  LEFT JOIN LATERAL (SELECT st.latitude, st.longitude FROM commerce_fulfilment_plan_stops st
		                      WHERE st.plan_mission_id = m.plan_mission_id AND st.stop_type = 'DROPOFF'
		                      ORDER BY st.sequence DESC LIMIT 1) d ON true
		 WHERE v.id = ANY($1) AND m.assigned_staff_id IS NOT NULL
		   AND m.status IN ('ASSIGNED','READY_FOR_PICKUP','CUSTODY_TRANSFERRED','OUT_FOR_DELIVERY','RETURN_REQUIRED','RETURNED')
		 ORDER BY v.id, m.assigned_at DESC NULLS LAST, m.id`, vendorOrderIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var vendorOrderID, missionID, status, business string
		var assignedAt, recordedAt *time.Time
		var updatedAt time.Time
		var riderLat, riderLng, heading, dropLat, dropLng *float64
		var riderName string
		if err = rows.Scan(&vendorOrderID, &missionID, &status, &assignedAt, &updatedAt, &business,
			&riderLat, &riderLng, &heading, &recordedAt, &dropLat, &dropLng, &riderName); err != nil {
			return nil, err
		}
		view := ownRiderDelivery(missionID, status, business, assignedAt, updatedAt)
		// The rider's own first name, when the business gave one.
		if first := strings.Fields(riderName); view.Rider != nil && len(first) > 0 {
			if name, err := commcontract.CleanDisplayName(first[0]); err == nil {
				view.Rider.FirstName = name
			}
		}
		// The rider's position is shared only while they carry the order.
		if view.Status == DeliveryPickedUp && riderLat != nil && riderLng != nil && recordedAt != nil &&
			time.Since(*recordedAt) < riderLocationFresh {
			view.RiderLocation = &CustomerRiderLocation{
				CustomerMapPoint: CustomerMapPoint{Latitude: *riderLat, Longitude: *riderLng},
				Heading:          heading, RecordedAt: recordedAt.UTC(),
			}
		}
		if view.Status == DeliveryPickedUp && dropLat != nil && dropLng != nil && (*dropLat != 0 || *dropLng != 0) {
			view.Destination = &CustomerMapPoint{Latitude: *dropLat, Longitude: *dropLng}
		}
		out[vendorOrderID] = view
	}
	return out, rows.Err()
}

// ownRiderDelivery shapes one own-rider mission for the customer. The chat
// reference is the mission, as fulfilmentgroup/rider_chat.go opens it.
func ownRiderDelivery(missionID, status, business string, assignedAt *time.Time, updatedAt time.Time) *CustomerDelivery {
	view := &CustomerDelivery{Status: DeliveryAssigned, AssignedAt: assignedAt, ChatReference: missionID}
	if status == "CUSTODY_TRANSFERRED" || status == "OUT_FOR_DELIVERY" || status == "EN_ROUTE_RECEIVER" || status == "ARRIVED_RECEIVER" {
		view.Status = DeliveryPickedUp
	}
	updated := updatedAt.UTC()
	view.UpdatedAt = &updated
	switch status {
	case "RETURNING":
		view.Status = DeliveryReturning
	case "RETURNED":
		view.Status = DeliveryReturned
	case "RECEIVER_UNAVAILABLE", "RETURN_REQUIRED":
		view.Status = DeliveryFailed
	}
	if view.Status == DeliveryReturning || view.Status == DeliveryReturned || view.Status == DeliveryFailed {
		view.ChatReference = ""
		return view
	}
	// Same name the rider has in the chat (fulfilmentgroup.riderChatName).
	view.Rider = &CustomerRider{FirstName: "Your rider"}
	if base := strings.TrimSpace(business); base != "" {
		if name, err := commcontract.CleanDisplayName(base + " rider"); err == nil {
			view.Rider.FirstName = name
		}
	}
	return view
}
