package inventory

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// Vendor receipts record a delivery into generic Inventory: a draft that
// names what arrived, then a post that moves it onto the shelf. They are the
// "Received a delivery" counterpart of stocktakes, which state a count.

type receiptLineRequest struct {
	InventoryItemID string     `json:"inventory_item_id"`
	Quantity        int64      `json:"quantity"`
	LotNumber       string     `json:"lot_number"`
	BatchNumber     string     `json:"batch_number"`
	ManufacturedAt  *time.Time `json:"manufactured_at"`
	BestBeforeAt    *time.Time `json:"best_before_at"`
	ExpiresAt       *time.Time `json:"expires_at"`
	UnitCostMinor   *int64     `json:"unit_cost_minor"`
}

type receiptRequest struct {
	BranchID    string               `json:"branch_id"`
	SourceRef   string               `json:"source_ref"`
	SupplierRef string               `json:"supplier_ref"`
	Notes       string               `json:"notes"`
	ReceivedAt  *time.Time           `json:"received_at"`
	Lines       []receiptLineRequest `json:"lines"`
}

func (r receiptRequest) input() CreateReceiptInput {
	in := CreateReceiptInput{
		BranchID:    strings.TrimSpace(r.BranchID),
		SourceRef:   r.SourceRef,
		SupplierRef: r.SupplierRef,
		Notes:       r.Notes,
	}
	if r.ReceivedAt != nil {
		in.ReceivedAt = *r.ReceivedAt
	}
	for _, line := range r.Lines {
		in.Lines = append(in.Lines, ReceiptLineInput{
			InventoryItemID: strings.TrimSpace(line.InventoryItemID),
			Quantity:        line.Quantity,
			LotNumber:       line.LotNumber,
			BatchNumber:     line.BatchNumber,
			ManufacturedAt:  line.ManufacturedAt,
			BestBeforeAt:    line.BestBeforeAt,
			ExpiresAt:       line.ExpiresAt,
			UnitCostMinor:   line.UnitCostMinor,
		})
	}
	return in
}

type receiptLineView struct {
	ID              string     `json:"id"`
	InventoryItemID string     `json:"inventory_item_id"`
	Quantity        int64      `json:"quantity"`
	LotNumber       string     `json:"lot_number,omitempty"`
	BatchNumber     string     `json:"batch_number,omitempty"`
	ManufacturedAt  *time.Time `json:"manufactured_at,omitempty"`
	BestBeforeAt    *time.Time `json:"best_before_at,omitempty"`
	ExpiresAt       *time.Time `json:"expires_at,omitempty"`
	UnitCostMinor   *int64     `json:"unit_cost_minor,omitempty"`
}

type receiptView struct {
	ID          string            `json:"id"`
	BranchID    string            `json:"branch_id"`
	SourceRef   string            `json:"source_ref,omitempty"`
	SupplierRef string            `json:"supplier_ref,omitempty"`
	Notes       string            `json:"notes,omitempty"`
	ReceivedAt  time.Time         `json:"received_at"`
	Status      string            `json:"status"`
	PostedAt    *time.Time        `json:"posted_at,omitempty"`
	CancelledAt *time.Time        `json:"cancelled_at,omitempty"`
	CreatedAt   time.Time         `json:"created_at"`
	UpdatedAt   time.Time         `json:"updated_at"`
	Version     int64             `json:"version"`
	Lines       []receiptLineView `json:"lines"`
}

func receiptViewOf(r Receipt) receiptView {
	out := receiptView{ID: r.ID, BranchID: r.BranchID, SourceRef: r.SourceRef, SupplierRef: r.SupplierRef,
		Notes: r.Notes, ReceivedAt: r.ReceivedAt, Status: r.Status, PostedAt: r.PostedAt,
		CancelledAt: r.CancelledAt, CreatedAt: r.CreatedAt, UpdatedAt: r.UpdatedAt, Version: r.Version,
		Lines: make([]receiptLineView, 0, len(r.Lines))}
	for _, line := range r.Lines {
		out.Lines = append(out.Lines, receiptLineView{ID: line.ID, InventoryItemID: line.InventoryItemID,
			Quantity: line.Quantity, LotNumber: line.LotNumber, BatchNumber: line.BatchNumber,
			ManufacturedAt: line.ManufacturedAt, BestBeforeAt: line.BestBeforeAt,
			ExpiresAt: line.ExpiresAt, UnitCostMinor: line.UnitCostMinor})
	}
	return out
}

func receiptHTTPError(err error) error {
	switch {
	case errors.Is(err, ErrInvalidQuantity):
		return apperrors.BadRequest("Each line needs an item and a quantity above zero.", err)
	case errors.Is(err, ErrReceiptNotFound), errors.Is(err, ErrItemNotFound):
		return apperrors.NotFound("This delivery or item was not found.", err)
	case errors.Is(err, ErrReceiptStateConflict):
		return apperrors.Conflict("This delivery has already been recorded or cancelled.", err)
	default:
		return operationalHTTPError(err)
	}
}

func (h *Handler) createReceipt(c *gin.Context) {
	var request receiptRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.RespondError(c, apperrors.BadRequest("Invalid delivery request.", err))
		return
	}
	actor, scope, ok := h.authorizedBranchPermission(c, request.BranchID, PermissionInventoryReceive)
	if !ok {
		return
	}
	out, err := h.service.CreateReceipt(c, actor, scope, request.input())
	if err != nil {
		httpx.RespondError(c, receiptHTTPError(err))
		return
	}
	inventoryRespond(c, http.StatusCreated, receiptViewOf(out))
}

func (h *Handler) postReceipt(c *gin.Context) {
	actor, err := h.actor(c)
	if err != nil {
		httpx.RespondError(c, err)
		return
	}
	id := c.Param("receiptId")
	branch, err := h.service.ReceiptBranch(c, actor.BusinessID, id)
	if err != nil {
		httpx.RespondError(c, receiptHTTPError(err))
		return
	}
	actor, scope, ok := h.authorizedBranchPermission(c, branch, PermissionInventoryReceive)
	if !ok {
		return
	}
	out, err := h.service.PostReceipt(c, actor, scope, id)
	if err != nil {
		httpx.RespondError(c, receiptHTTPError(err))
		return
	}
	inventoryRespond(c, http.StatusOK, receiptViewOf(out))
}

// ReceiptBranch resolves the branch a receipt belongs to, so permission is
// checked against that branch rather than one the caller names.
func (s *StockService) ReceiptBranch(ctx context.Context, businessID, id string) (string, error) {
	var branchID string
	err := s.db.QueryRow(ctx, `SELECT branch_id FROM inventory_receipts WHERE id=$1 AND business_id=$2`,
		id, businessID).Scan(&branchID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrReceiptNotFound
	}
	return branchID, err
}
