package orders

import (
	"context"
	"errors"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// A customer rates the shop or restaurant behind one delivered vendor order.
// The rider is rated through dispatch, which owns the delivery.

// OrderReview is one customer's rating of one vendor order.
type OrderReview struct {
	VendorOrderID string    `json:"vendor_order_id"`
	BranchID      string    `json:"branch_id"`
	Rating        int       `json:"rating"`
	Tags          []string  `json:"tags"`
	Comment       string    `json:"comment,omitempty"`
	CreatedAt     time.Time `json:"created_at"`
	// Shown to the vendor beside the review: the customer's first name and
	// photo, when the customer service gives them.
	ReviewerName     string `json:"reviewer_name,omitempty"`
	ReviewerPhotoURL string `json:"reviewer_photo_url,omitempty"`
	customerID       string
}

// RatingSummary is a branch's average and how many ratings it rests on.
type RatingSummary struct {
	BranchID string  `json:"branch_id"`
	Average  float64 `json:"average"`
	Count    int     `json:"count"`
	// Stars counts ratings by score: Stars[0] is one star, Stars[4] five.
	Stars [5]int `json:"stars"`
}

// SubmitReviewInput is a customer's rating; VendorOrderID may be empty when
// the order has a single vendor.
type SubmitReviewInput struct {
	VendorOrderID string   `json:"vendor_order_id"`
	Rating        int      `json:"rating"`
	Tags          []string `json:"tags"`
	Comment       string   `json:"comment"`
}

var (
	ErrReviewNotDelivered = errors.New("only a delivered order can be rated")
	ErrReviewExists       = errors.New("this order has already been rated")
)

const maxReviewTags = 6

// SubmitReview records the customer's rating of one delivered vendor order.
func (s *Service) SubmitReview(ctx context.Context, customerID, orderID string, in SubmitReviewInput) (OrderReview, error) {
	if in.Rating < 1 || in.Rating > 5 {
		return OrderReview{}, apperrors.Validation("Choose from 1 to 5 stars.", nil)
	}
	comment := strings.TrimSpace(in.Comment)
	if len(comment) > 1000 {
		return OrderReview{}, apperrors.Validation("Keep the comment under 1000 characters.", nil)
	}
	tags := make([]string, 0, len(in.Tags))
	for _, tag := range in.Tags {
		if tag = strings.TrimSpace(tag); tag != "" && len(tag) <= 40 && len(tags) < maxReviewTags {
			tags = append(tags, tag)
		}
	}
	order, err := s.GetForCustomer(ctx, customerID, orderID)
	if err != nil {
		return OrderReview{}, err
	}
	var target *VendorOrder
	for i := range order.VendorOrders {
		vo := &order.VendorOrders[i]
		if in.VendorOrderID == vo.ID || (in.VendorOrderID == "" && len(order.VendorOrders) == 1) {
			target = vo
		}
	}
	if target == nil {
		return OrderReview{}, ErrOrderNotFound
	}
	if target.Status != VendorStatusDelivered && target.Status != VendorStatusCompleted {
		return OrderReview{}, ErrReviewNotDelivered
	}
	review := OrderReview{VendorOrderID: target.ID, BranchID: target.BranchID, Rating: in.Rating, Tags: tags, Comment: comment}
	err = s.store.db.QueryRow(ctx, `
		INSERT INTO commerce_order_reviews
			(id, vendor_order_id, parent_order_id, customer_id, business_id, branch_id, rating, tags, comment)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
		ON CONFLICT (vendor_order_id) DO NOTHING
		RETURNING created_at`,
		"crv_"+uuid.NewString(), target.ID, order.ID, customerID, target.BusinessID, target.BranchID,
		in.Rating, tags, comment).Scan(&review.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return OrderReview{}, ErrReviewExists
	}
	return review, err
}

// ReviewsForOrder returns the customer's own ratings on one order.
func (s *Service) ReviewsForOrder(ctx context.Context, customerID, orderID string) ([]OrderReview, error) {
	order, err := s.GetForCustomer(ctx, customerID, orderID)
	if err != nil {
		return nil, err
	}
	return s.queryReviews(ctx, `WHERE parent_order_id=$1 AND customer_id=$2 ORDER BY created_at`, order.ID, customerID)
}

// BranchRatings summarises the ratings of several branches at once, for
// store lists. Branches with no ratings are left out.
func (s *Service) BranchRatings(ctx context.Context, branchIDs []string) (map[string]RatingSummary, error) {
	out := map[string]RatingSummary{}
	if len(branchIDs) == 0 {
		return out, nil
	}
	rows, err := s.store.db.Query(ctx, `
		SELECT branch_id, rating, count(*) FROM commerce_order_reviews
		 WHERE branch_id = ANY($1) GROUP BY branch_id, rating`, branchIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var branch string
		var rating, count int
		if err := rows.Scan(&branch, &rating, &count); err != nil {
			return nil, err
		}
		summary := out[branch]
		summary.BranchID = branch
		if rating >= 1 && rating <= 5 {
			summary.Stars[rating-1] += count
		}
		out[branch] = summary
	}
	for branch, summary := range out {
		total := 0
		for i, n := range summary.Stars {
			summary.Count += n
			total += n * (i + 1)
		}
		if summary.Count > 0 {
			summary.Average = math.Round(float64(total)/float64(summary.Count)*10) / 10
		}
		out[branch] = summary
	}
	return out, rows.Err()
}

// VendorReviews lists the most recent ratings for one of the vendor's branches.
func (s *Service) VendorReviews(ctx context.Context, actor Actor, branchID string, limit int) (RatingSummary, []OrderReview, error) {
	scope, err := s.authorize(ctx, actor, PermOrdersRead)
	if err != nil {
		return RatingSummary{}, nil, err
	}
	if strings.TrimSpace(branchID) == "" || !scope.Covers(branchID) {
		return RatingSummary{}, nil, ErrForbidden
	}
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	summaries, err := s.BranchRatings(ctx, []string{branchID})
	if err != nil {
		return RatingSummary{}, nil, err
	}
	summary := summaries[branchID]
	summary.BranchID = branchID
	reviews, err := s.queryReviews(ctx, `WHERE business_id=$1 AND branch_id=$2 ORDER BY created_at DESC LIMIT `+strconv.Itoa(limit),
		actor.VendorID, branchID)
	if err == nil {
		s.addReviewers(ctx, reviews)
	}
	return summary, reviews, err
}

func (s *Service) queryReviews(ctx context.Context, where string, args ...any) ([]OrderReview, error) {
	rows, err := s.store.db.Query(ctx, `
		SELECT vendor_order_id, branch_id, rating, tags, comment, created_at, customer_id
		  FROM commerce_order_reviews `+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []OrderReview{}
	for rows.Next() {
		var r OrderReview
		if err := rows.Scan(&r.VendorOrderID, &r.BranchID, &r.Rating, &r.Tags, &r.Comment, &r.CreatedAt, &r.customerID); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// ReviewerDirectory gives a customer's public first name and photo.
type ReviewerDirectory interface {
	Reviewer(ctx context.Context, customerID string) (name, photoURL string, err error)
}

// SetReviewers lets vendor review lists show who wrote each review.
func (s *Service) SetReviewers(d ReviewerDirectory) { s.reviewers = d }

// addReviewers fills in each reviewer once per customer. A failed lookup
// only costs that review its name and photo.
func (s *Service) addReviewers(ctx context.Context, reviews []OrderReview) {
	if s.reviewers == nil {
		return
	}
	type who struct{ name, photo string }
	seen := map[string]who{}
	for i := range reviews {
		id := reviews[i].customerID
		if id == "" {
			continue
		}
		w, ok := seen[id]
		if !ok {
			name, photo, err := s.reviewers.Reviewer(ctx, id)
			if err == nil {
				w = who{name, photo}
			}
			seen[id] = w
		}
		reviews[i].ReviewerName, reviews[i].ReviewerPhotoURL = w.name, w.photo
	}
}

func reviewHTTPError(err error) error {
	switch {
	case errors.Is(err, ErrReviewNotDelivered):
		return apperrors.Conflict("You can rate this order once it has been delivered.", err)
	case errors.Is(err, ErrReviewExists):
		return apperrors.Conflict("You have already rated this order.", err)
	default:
		return orderHTTPError(err)
	}
}

func (h *Handler) submitReview(c *gin.Context) {
	customerID, ok := customerSubject(c)
	if !ok {
		return
	}
	var in SubmitReviewInput
	if err := c.ShouldBindJSON(&in); err != nil {
		httpx.RespondError(c, apperrors.BadRequest("Invalid rating.", err))
		return
	}
	review, err := h.service.SubmitReview(c.Request.Context(), customerID, c.Param("orderId"), in)
	if err != nil {
		httpx.RespondError(c, reviewHTTPError(err))
		return
	}
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": review})
}

func (h *Handler) listOrderReviews(c *gin.Context) {
	customerID, ok := customerSubject(c)
	if !ok {
		return
	}
	reviews, err := h.service.ReviewsForOrder(c.Request.Context(), customerID, c.Param("orderId"))
	if err != nil {
		httpx.RespondError(c, reviewHTTPError(err))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"items": reviews}})
}

func (h *Handler) branchRatings(c *gin.Context) {
	ids := []string{}
	for _, id := range strings.Split(c.Query("branch_ids"), ",") {
		if id = strings.TrimSpace(id); id != "" && len(ids) < 100 {
			ids = append(ids, id)
		}
	}
	summaries, err := h.service.BranchRatings(c.Request.Context(), ids)
	if err != nil {
		httpx.RespondError(c, reviewHTTPError(err))
		return
	}
	items := make([]RatingSummary, 0, len(summaries))
	for _, id := range ids {
		if summary, ok := summaries[id]; ok {
			items = append(items, summary)
		}
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"items": items}})
}

func (h *Handler) listVendorReviews(c *gin.Context) {
	actor, ok := vendorActor(c)
	if !ok {
		return
	}
	limit, _ := strconv.Atoi(c.Query("limit"))
	summary, reviews, err := h.service.VendorReviews(c.Request.Context(), actor, c.Query("branch_id"), limit)
	if err != nil {
		httpx.RespondError(c, reviewHTTPError(err))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"summary": summary, "items": reviews}})
}
