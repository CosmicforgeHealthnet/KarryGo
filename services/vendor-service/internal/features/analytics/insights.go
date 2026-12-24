package analytics

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/apperrors"
)

// PermissionRead is the same permission as Earnings: Insights sits under it.
const PermissionRead = "vendor.finance.read"

// lagos is West Africa Time. It has no daylight saving, so a fixed zone is
// exact and needs no tz database in the image.
var lagos = time.FixedZone("WAT", 3600)

// maxOrders bounds one read; a year of a busy store stays well under it.
const maxOrders = 20000

type Actor struct{ StaffID, VendorID, SessionID string }

type Authorizer interface {
	Authorize(context.Context, string, string, *string) (bool, error)
}

type Service struct {
	db         *pgxpool.Pool
	authorizer Authorizer
}

func NewService(db *pgxpool.Pool, authorizer Authorizer) *Service {
	return &Service{db: db, authorizer: authorizer}
}

type DayPoint struct {
	Date       string `json:"date"`
	Orders     int    `json:"orders"`
	SalesMinor int64  `json:"sales_minor"`
}

type TopItem struct {
	ItemRef    string `json:"item_ref"`
	Name       string `json:"name"`
	Quantity   int64  `json:"quantity"`
	SalesMinor int64  `json:"sales_minor"`
}

type ReasonCount struct {
	Code  string `json:"code"`
	Count int    `json:"count"`
}

// Insights is one period of a store's trading, in Lagos time.
type Insights struct {
	From               time.Time     `json:"from"`
	To                 time.Time     `json:"to"`
	Orders             int           `json:"orders"`
	Completed          int           `json:"completed"`
	Cancelled          int           `json:"cancelled"`
	SalesMinor         int64         `json:"sales_minor"`
	AverageOrderMinor  int64         `json:"average_order_minor"`
	Customers          int           `json:"customers"`
	NewCustomers       int           `json:"new_customers"`
	RepeatCustomers    int           `json:"repeat_customers"`
	PreviousOrders     int           `json:"previous_orders"`
	PreviousSalesMinor int64         `json:"previous_sales_minor"`
	Days               []DayPoint    `json:"days"`
	Hours              []int         `json:"hours"`
	Weekdays           []int         `json:"weekdays"`
	TopItems           []TopItem     `json:"top_items"`
	CancelReasons      []ReasonCount `json:"cancel_reasons"`
}

type orderRow struct {
	customer string
	status   string
	reason   string
	sales    int64
	at       time.Time
}

func (s *Service) require(ctx context.Context, actor Actor) error {
	if actor.StaffID == "" || actor.VendorID == "" || actor.SessionID == "" {
		return apperrors.Unauthorized("Authentication is required.", nil)
	}
	if s == nil || s.db == nil || s.authorizer == nil {
		return apperrors.Internal("Vendor insights are unavailable.", nil)
	}
	allowed, err := s.authorizer.Authorize(ctx, actor.StaffID, PermissionRead, nil)
	if err != nil {
		return err
	}
	if !allowed {
		return apperrors.Forbidden("You do not have access to Vendor insights.", nil)
	}
	return nil
}

// Insights reads one window (up to a year) and the window before it.
func (s *Service) Insights(ctx context.Context, actor Actor, branchID string, from, to time.Time) (Insights, error) {
	if err := s.require(ctx, actor); err != nil {
		return Insights{}, err
	}
	if !to.After(from) {
		return Insights{}, apperrors.Validation("to must be after from.", nil)
	}
	if to.Sub(from) > 366*24*time.Hour {
		return Insights{}, apperrors.Validation("Insights cover a year at most.", nil)
	}
	rows, err := s.orders(ctx, actor.VendorID, branchID, from, to)
	if err != nil {
		return Insights{}, err
	}
	out := Summarise(rows, from, to)

	previous, err := s.orders(ctx, actor.VendorID, branchID, from.Add(-to.Sub(from)), from)
	if err != nil {
		return Insights{}, err
	}
	for _, r := range previous {
		if r.status != "CANCELLED" {
			out.PreviousOrders++
			out.PreviousSalesMinor += r.sales
		}
	}

	customers := make([]string, 0, out.Customers)
	seen := map[string]bool{}
	for _, r := range rows {
		if r.customer != "" && !seen[r.customer] {
			seen[r.customer] = true
			customers = append(customers, r.customer)
		}
	}
	if len(customers) > 0 {
		firsts, err := s.db.Query(ctx, `SELECT customer_id, min(created_at) FROM commerce_vendor_orders
			WHERE business_id=$1 AND ($2='' OR branch_id=$2) AND customer_id = ANY($3) GROUP BY customer_id`,
			actor.VendorID, branchID, customers)
		if err != nil {
			return Insights{}, err
		}
		for firsts.Next() {
			var id string
			var first time.Time
			if err := firsts.Scan(&id, &first); err != nil {
				firsts.Close()
				return Insights{}, err
			}
			if !first.Before(from) {
				out.NewCustomers++
			}
		}
		firsts.Close()
		if err := firsts.Err(); err != nil {
			return Insights{}, err
		}
	}

	items, err := s.db.Query(ctx, `SELECT l.item_ref, max(l.item_name), sum(l.quantity)::bigint, sum(l.quoted_total_minor)::bigint
		FROM commerce_vendor_order_lines l JOIN commerce_vendor_orders o ON o.id=l.vendor_order_id
		WHERE o.business_id=$1 AND ($2='' OR o.branch_id=$2) AND o.created_at>=$3 AND o.created_at<$4
		AND o.status<>'CANCELLED'
		GROUP BY l.item_ref ORDER BY sum(l.quantity) DESC, sum(l.quoted_total_minor) DESC LIMIT 5`,
		actor.VendorID, branchID, from, to)
	if err != nil {
		return Insights{}, err
	}
	defer items.Close()
	for items.Next() {
		var item TopItem
		if err := items.Scan(&item.ItemRef, &item.Name, &item.Quantity, &item.SalesMinor); err != nil {
			return Insights{}, err
		}
		out.TopItems = append(out.TopItems, item)
	}
	return out, items.Err()
}

func (s *Service) orders(ctx context.Context, vendorID, branchID string, from, to time.Time) ([]orderRow, error) {
	rows, err := s.db.Query(ctx, `SELECT customer_id, status, cancel_reason_code, product_subtotal_minor, created_at
		FROM commerce_vendor_orders
		WHERE business_id=$1 AND ($2='' OR branch_id=$2) AND created_at>=$3 AND created_at<$4
		ORDER BY created_at LIMIT $5`, vendorID, branchID, from, to, maxOrders)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []orderRow
	for rows.Next() {
		var r orderRow
		if err := rows.Scan(&r.customer, &r.status, &r.reason, &r.sales, &r.at); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// Summarise turns one window's orders into totals, a point for every day,
// busy hours and weekdays (Monday first) and cancellation reasons.
func Summarise(rows []orderRow, from, to time.Time) Insights {
	out := Insights{
		From: from, To: to,
		Days: []DayPoint{}, Hours: make([]int, 24), Weekdays: make([]int, 7),
		TopItems: []TopItem{}, CancelReasons: []ReasonCount{},
	}
	index := map[string]int{}
	start := from.In(lagos)
	day := time.Date(start.Year(), start.Month(), start.Day(), 0, 0, 0, 0, lagos)
	for ; day.Before(to); day = day.AddDate(0, 0, 1) {
		key := day.Format("2006-01-02")
		index[key] = len(out.Days)
		out.Days = append(out.Days, DayPoint{Date: key})
	}
	perCustomer := map[string]int{}
	reasons := map[string]int{}
	for _, r := range rows {
		out.Orders++
		if r.status == "CANCELLED" {
			out.Cancelled++
			code := r.reason
			if code == "" {
				code = "OTHER"
			}
			reasons[code]++
			continue
		}
		if r.status == "COMPLETED" || r.status == "DELIVERED" {
			out.Completed++
		}
		out.SalesMinor += r.sales
		at := r.at.In(lagos)
		if i, ok := index[at.Format("2006-01-02")]; ok {
			out.Days[i].Orders++
			out.Days[i].SalesMinor += r.sales
		}
		out.Hours[at.Hour()]++
		out.Weekdays[(int(at.Weekday())+6)%7]++
		if r.customer != "" {
			perCustomer[r.customer]++
		}
	}
	if paid := out.Orders - out.Cancelled; paid > 0 {
		out.AverageOrderMinor = out.SalesMinor / int64(paid)
	}
	out.Customers = len(perCustomer)
	for _, n := range perCustomer {
		if n > 1 {
			out.RepeatCustomers++
		}
	}
	for code, n := range reasons {
		out.CancelReasons = append(out.CancelReasons, ReasonCount{Code: code, Count: n})
	}
	sort.Slice(out.CancelReasons, func(i, j int) bool {
		if out.CancelReasons[i].Count != out.CancelReasons[j].Count {
			return out.CancelReasons[i].Count > out.CancelReasons[j].Count
		}
		return out.CancelReasons[i].Code < out.CancelReasons[j].Code
	})
	return out
}
