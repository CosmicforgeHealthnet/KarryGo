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
