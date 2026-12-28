package orders

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// ShopDeliveryConfirmWindow is how long a customer has to answer "Did you
// get your order?" after a shop marks its own delivery done. With no answer
// the delivery confirms itself and the shop is paid.
const ShopDeliveryConfirmWindow = 24 * time.Hour

// ShopDelivery is the customer's answer to a delivery the shop marked done
// itself (its rider had no app to verify the customer's code).
type ShopDelivery struct {
	Outcome     string     `json:"outcome"` // WAITING, CONFIRMED, AUTO_CONFIRMED, DISPUTED
	MarkedAt    time.Time  `json:"marked_at"`
	ConfirmBy   time.Time  `json:"confirm_by"`
	DecidedAt   *time.Time `json:"decided_at,omitempty"`
	ProblemNote string     `json:"problem_note,omitempty"`
}

var (
	// ErrDeliveryAwaitingCustomer: the shop marked the delivery done and the
	// customer hasn't confirmed it yet, so it can't be completed (and paid).
	ErrDeliveryAwaitingCustomer = errors.New("waiting for the customer to confirm the delivery")
	// ErrNoDeliveryToConfirm: nothing on this order is waiting for an answer.
	ErrNoDeliveryToConfirm = errors.New("this delivery is not waiting for an answer")
)

func (s *Store) shopDeliveries(ctx context.Context, vendorOrderIDs []string) (map[string]*ShopDelivery, error) {
	out := map[string]*ShopDelivery{}
	if s == nil || s.db == nil || len(vendorOrderIDs) == 0 {
		return out, nil
	}
	rows, err := s.db.Query(ctx, `SELECT vendor_order_id, outcome, marked_at, decided_at, customer_note
		FROM commerce_shop_delivery_confirmations WHERE vendor_order_id = ANY($1)`, vendorOrderIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var d ShopDelivery
		if err = rows.Scan(&id, &d.Outcome, &d.MarkedAt, &d.DecidedAt, &d.ProblemNote); err != nil {
			return nil, err
		}
		d.ConfirmBy = d.MarkedAt.Add(ShopDeliveryConfirmWindow)
		out[id] = &d
	}
	return out, rows.Err()
}

// attachShopDelivery adds the customer's answer to vendor-own orders that a
// shop marked delivered, for both the shop's and the customer's views.
func (s *Service) attachShopDelivery(ctx context.Context, orders ...*VendorOrder) {
	if s == nil || s.store == nil {
		return
	}
	var ids []string
	for _, o := range orders {
		if o.DeliveryResponsibility == DeliveryVendorOwn &&
			(o.Status == VendorStatusDelivered || o.Status == VendorStatusCompleted) {
			ids = append(ids, o.ID)
		}
	}
	found, err := s.store.shopDeliveries(ctx, ids)
	if err != nil {
		return
	}
	for _, o := range orders {
		if d, ok := found[o.ID]; ok {
			o.ShopDelivery = d
		}
	}
}

// ShopMarkDelivered is a shop telling Karryam its own rider delivered an
// order the rider couldn't verify in the app. The order shows as delivered,
// and waits for the customer before the shop is paid.
func (s *Service) ShopMarkDelivered(ctx context.Context, actor Actor, vendorOrderID string, expectedVersion int64) (VendorOrder, ParentOrder, error) {
	if s == nil || !s.enabled || s.store == nil {
		return VendorOrder{}, ParentOrder{}, ErrDependencyMissing
	}
	scope, err := s.authorize(ctx, actor, PermOrdersManage)
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	current, err := s.store.GetVendorOrderForVendor(ctx, actor.VendorID, strings.TrimSpace(vendorOrderID))
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	if !scope.Covers(current.BranchID) {
		return VendorOrder{}, ParentOrder{}, ErrOrderNotFound
	}
	if current.DeliveryResponsibility != DeliveryVendorOwn {
		// Karryam's riders confirm their own deliveries.
		return VendorOrder{}, ParentOrder{}, ErrForbidden
	}
	switch current.Status {
	case VendorStatusHandedOver, VendorStatusPickedUp, VendorStatusDelivering:
	default:
		return VendorOrder{}, ParentOrder{}, ErrOrderConflict
	}
	moved, parent, err := s.store.Transition(ctx, TransitionRequest{
		VendorOrderID: current.ID, ExpectedVersion: expectedVersion, Transition: TransitionDelivered,
		ActorType: "VENDOR_STAFF", ActorRef: actor.StaffID, BusinessID: actor.VendorID,
	}, s.now().UTC())
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	if _, err = s.store.db.Exec(ctx, `INSERT INTO commerce_shop_delivery_confirmations
		(vendor_order_id, business_id, marked_by, marked_at) VALUES ($1,$2,$3,$4)
		ON CONFLICT (vendor_order_id) DO NOTHING`, moved.ID, actor.VendorID, actor.StaffID, s.now().UTC()); err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	moved, parent, err = s.afterTransition(ctx, moved, parent, current.Status)
	if err != nil {
		return VendorOrder{}, ParentOrder{}, err
	}
	s.attachShopDelivery(ctx, &moved)
	s.notifyOrderProgress(moved.ID)
	return moved, parent, nil
}

// AnswerShopDelivery is the customer answering "Did you get your order?".
// Yes completes the order (the shop is paid). A problem keeps the money held
// for Karryam support, who can refund it.
func (s *Service) AnswerShopDelivery(ctx context.Context, customerID, vendorOrderID string, received bool, note string) (VendorOrder, error) {
	if s == nil || !s.enabled || s.store == nil {
		return VendorOrder{}, ErrDependencyMissing
	}
	note = strings.TrimSpace(note)
	if len([]rune(note)) > 500 {
		note = string([]rune(note)[:500])
	}
	order, err := s.store.GetVendorOrderForCustomer(ctx, customerID, strings.TrimSpace(vendorOrderID))
	if err != nil {
		return VendorOrder{}, err
	}
	outcome := "DISPUTED"
	if received {
		outcome = "CONFIRMED"
	}
	tag, err := s.store.db.Exec(ctx, `UPDATE commerce_shop_delivery_confirmations
		SET outcome=$2, decided_at=$3, customer_note=$4
		WHERE vendor_order_id=$1 AND outcome='WAITING'`, order.ID, outcome, s.now().UTC(), note)
	if err != nil {
		return VendorOrder{}, err
	}
	if tag.RowsAffected() == 0 {
		return VendorOrder{}, ErrNoDeliveryToConfirm
	}
	if received {
		if completed, completeErr := s.completeShopDelivery(ctx, order.ID, order.BusinessID, "CUSTOMER", customerID); completeErr == nil {
			order = completed
		}
	}
	s.attachShopDelivery(ctx, &order)
	s.notifyOrderProgress(order.ID)
	return order, nil
}

// completeShopDelivery completes a confirmed shop delivery, which releases
// the shop's money for it. Retry-safe: an order already completed is left.
func (s *Service) completeShopDelivery(ctx context.Context, vendorOrderID, businessID, actorType, actorRef string) (VendorOrder, error) {
	current, err := s.store.GetVendorOrderForVendor(ctx, businessID, vendorOrderID)
	if err != nil {
		return VendorOrder{}, err
	}
	if current.Status != VendorStatusDelivered {
		return current, nil
	}
	moved, parent, err := s.store.Transition(ctx, TransitionRequest{
		VendorOrderID: current.ID, ExpectedVersion: current.Version, Transition: TransitionComplete,
		ActorType: actorType, ActorRef: actorRef, BusinessID: businessID,
	}, s.now().UTC())
	if err != nil {
		return VendorOrder{}, err
	}
	moved, _, err = s.afterTransition(ctx, moved, parent, current.Status)
	return moved, err
}

// AutoConfirmShopDeliveries confirms shop deliveries the customer didn't
// answer within the window and completes them, so the shop is paid. A
// delivery the customer disputed is never auto-confirmed.
func (s *Service) AutoConfirmShopDeliveries(ctx context.Context, limit int) (int, error) {
	if s == nil || !s.enabled || s.store == nil || s.store.db == nil {
		return 0, nil
	}
	if limit <= 0 {
		limit = 100
	}
	rows, err := s.store.db.Query(ctx, `UPDATE commerce_shop_delivery_confirmations
		SET outcome='AUTO_CONFIRMED', decided_at=now()
		WHERE vendor_order_id IN (
			SELECT vendor_order_id FROM commerce_shop_delivery_confirmations
			WHERE outcome='WAITING' AND marked_at < $1
			ORDER BY marked_at LIMIT $2 FOR UPDATE SKIP LOCKED)
		RETURNING vendor_order_id, business_id`, s.now().UTC().Add(-ShopDeliveryConfirmWindow), limit)
	if err != nil {
		return 0, err
	}
	type due struct{ id, business string }
	var list []due
	for rows.Next() {
		var d due
		if err = rows.Scan(&d.id, &d.business); err != nil {
			rows.Close()
			return 0, err
		}
		list = append(list, d)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return 0, err
	}
	done := 0
	var firstErr error
	for _, d := range list {
		if _, err := s.completeShopDelivery(ctx, d.id, d.business, "PLATFORM", "shop-delivery-auto-confirm"); err != nil {
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		s.notifyOrderProgress(d.id)
		done++
	}
	return done, firstErr
}

// shopDeliveryBlocksCompletion reports whether a shop-marked delivery is
// still waiting for, or disputed by, the customer.
func (s *Service) shopDeliveryBlocksCompletion(ctx context.Context, vendorOrderID string) (bool, error) {
	var outcome string
	err := s.store.db.QueryRow(ctx, `SELECT outcome FROM commerce_shop_delivery_confirmations WHERE vendor_order_id=$1`, vendorOrderID).Scan(&outcome)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return outcome == "WAITING" || outcome == "DISPUTED", nil
}
