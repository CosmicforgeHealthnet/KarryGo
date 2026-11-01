package assets

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	media "cosmicforge/logistics/services/vendor-service/internal/integrations/media"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// Customer image reads.
//
// A customer view returns opaque private media refs. This route streams one of
// them only when the ref is attached to something a customer may already see:
// an ACTIVE food item or shop product of an ACTIVE business, or the brand of an
// ACTIVE business. Nothing else is resolvable here, so onboarding documents,
// KYC files, receipts and pastry references can never be read through it.

// CustomerQueryer is the read the handler needs; *pgxpool.Pool satisfies it.
type CustomerQueryer interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}

// CustomerHandler serves GET /media/:ref under the customer commerce group.
type CustomerHandler struct {
	db    CustomerQueryer
	media *media.Client
}

func NewCustomerHandler(db CustomerQueryer, client *media.Client) *CustomerHandler {
	return &CustomerHandler{db: db, media: client}
}

// customerTarget finds the visible record a ref is bound to. The kind and
// target are then checked again against Media's own binding of the object.
func (h *CustomerHandler) customerTarget(ctx context.Context, ref string) (kind, target, business string, err error) {
	err = h.db.QueryRow(ctx, `SELECT kind,target,business_id FROM (
		SELECT 'FOOD_ITEM' AS kind,m.item_id AS target,m.business_id,1 AS rank
		  FROM food_item_media m
		  JOIN food_items i ON i.id=m.item_id AND i.business_id=m.business_id
		  JOIN vendor_businesses b ON b.id=m.business_id
		 WHERE m.media_ref=$1 AND i.status='ACTIVE' AND b.status='ACTIVE'
		UNION ALL
		SELECT 'SHOP_PRODUCT',m.product_id,m.business_id,2
		  FROM shop_product_media m
		  JOIN shop_products p ON p.id=m.product_id AND p.business_id=m.business_id
		  JOIN vendor_businesses b ON b.id=m.business_id
		 WHERE m.media_ref=$1 AND p.status='ACTIVE' AND b.status='ACTIVE'
		UNION ALL
		SELECT 'BRAND',br.id,br.business_id,3
		  FROM vendor_brands br
		  JOIN vendor_businesses b ON b.id=br.business_id
		 WHERE b.status='ACTIVE'
		   AND (br.media_refs @> jsonb_build_array(jsonb_build_object('media_ref',$1::text))
		        OR br.media_refs @> jsonb_build_array($1::text))
		) t ORDER BY rank,target LIMIT 1`, ref).Scan(&kind, &target, &business)
	return kind, target, business, err
}

func (h *CustomerHandler) content(c *gin.Context) {
	ref := strings.TrimSpace(c.Param("ref"))
	notFound := func() { httpx.RespondError(c, apperrors.NotFound("Image not found.", nil)) }
	if ref == "" || len(ref) > 200 || h.media == nil || isNil(h.db) {
		notFound()
		return
	}
	kind, target, business, err := h.customerTarget(c, ref)
	if errors.Is(err, pgx.ErrNoRows) {
		notFound()
		return
	}
	if err != nil {
		httpx.RespondError(c, apperrors.Unavailable("Images are temporarily unavailable.", nil))
		return
	}
	object, err := h.media.GetObject(c, business, ref)
	if err != nil {
		httpx.RespondError(c, apperrors.Unavailable("Images are temporarily unavailable.", nil))
		return
	}
	if object.ID != ref || object.OwnerReference != business || object.OwnerService != "vendor-service" ||
		object.BindingType != "ASSET" || object.BindingID != kind+":"+target || object.UploadPurpose != purpose(kind) ||
		object.DeletionState != "ACTIVE" || object.UploadStatus != "COMPLETED" || object.SafetyStatus != "SAFE" ||
		object.SizeBytes <= 0 || object.SizeBytes > MaxBytes ||
		(object.MIMEType != "image/jpeg" && object.MIMEType != "image/png" && object.MIMEType != "image/webp") {
		notFound()
		return
	}
	bytes, err := h.media.AssetContent(c, business, object.ID, MaxBytes)
	sum := sha256.Sum256(bytes)
	if err != nil || int64(len(bytes)) != object.SizeBytes || hex.EncodeToString(sum[:]) != object.Checksum {
		httpx.RespondError(c, apperrors.Unavailable("Image content could not be verified.", nil))
		return
	}
	c.Header("Cache-Control", "private, max-age=3600")
	c.Header("X-Content-Type-Options", "nosniff")
	c.Header("ETag", `"`+object.Checksum+`"`)
	c.Data(200, object.MIMEType, bytes)
}

// RegisterCustomerRoutes mounts GET /media/:ref. The caller supplies the same
// customer bearer, contract gate and rate limit used by discovery.
func RegisterCustomerRoutes(group *gin.RouterGroup, h *CustomerHandler, guards ...gin.HandlerFunc) {
	if group == nil || h == nil {
		return
	}
	group.GET("/media/:ref", append(append([]gin.HandlerFunc{}, guards...), h.content)...)
}

func isNil(q CustomerQueryer) bool {
	if q == nil {
		return true
	}
	pool, ok := q.(*pgxpool.Pool)
	return ok && pool == nil
}
