package chat

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/commcontract"
)

// PhotoPath is where a rider's chat photo is served, through the gateway.
const PhotoPath = "/api/v1/dispatch/chat-photos/"

// photoTTL is how long a chat photo link works. The rider's app renews it
// every time it opens chat, so a link in use never runs out.
const photoTTL = 30 * 24 * time.Hour

// AvatarOpener reads a rider's stored profile photo.
type AvatarOpener interface {
	OpenAvatar(providerID, reference string) (io.ReadCloser, string, error)
}

// PhotoLinks gives riders a chat photo the people they chat with can load
// without signing in: the rider's photo is private storage, so the link is
// signed, names only that rider and expires. Nothing else is reachable
// through it.
type PhotoLinks struct {
	key    []byte
	db     *pgxpool.Pool
	avatar AvatarOpener
	now    func() time.Time
}

// NewPhotoLinks signs with a key derived from secret. Nil when anything is
// missing, which keeps riders on initials.
func NewPhotoLinks(secret []byte, db *pgxpool.Pool, avatar AvatarOpener) *PhotoLinks {
	if len(secret) == 0 || db == nil || avatar == nil {
		return nil
	}
	k := sha256.Sum256(append([]byte("dispatch-chat-photo:"), secret...))
	return &PhotoLinks{key: k[:], db: db, avatar: avatar, now: time.Now}
}

func (p *PhotoLinks) sign(riderID string, exp int64) string {
	m := hmac.New(sha256.New, p.key)
	m.Write([]byte(riderID + "|" + strconv.FormatInt(exp, 10)))
	return hex.EncodeToString(m.Sum(nil))[:40]
}

// photo is the rider's stored photo reference, "" when they have none.
func (p *PhotoLinks) photo(ctx context.Context, riderID string) (string, error) {
	var ref *string
	err := p.db.QueryRow(ctx, `SELECT profile_photo_url FROM providers WHERE id::text = $1`, riderID).Scan(&ref)
	if errors.Is(err, pgx.ErrNoRows) || ref == nil {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	return *ref, nil
}

// Link is the rider's signed chat photo path, or "" when they have no photo.
// A failed lookup only costs the photo.
func (p *PhotoLinks) Link(ctx context.Context, riderID string) string {
	if p == nil || !commcontract.ValidRef(riderID) {
		return ""
	}
	if ref, err := p.photo(ctx, riderID); err != nil || ref == "" {
		return ""
	}
	exp := p.now().Add(photoTTL).Unix()
	return PhotoPath + url.PathEscape(riderID) + "?e=" + strconv.FormatInt(exp, 10) + "&s=" + p.sign(riderID, exp)
}

// Serve answers a signed chat photo link. Every refusal looks the same, so a
// link reveals nothing about riders it does not name.
func (p *PhotoLinks) Serve(c *gin.Context) {
	notFound := func() { c.AbortWithStatus(http.StatusNotFound) }
	rider := c.Param("rider")
	exp, err := strconv.ParseInt(c.Query("e"), 10, 64)
	if err != nil || !commcontract.ValidRef(rider) || p.now().Unix() > exp ||
		!hmac.Equal([]byte(c.Query("s")), []byte(p.sign(rider, exp))) {
		notFound()
		return
	}
	ref, err := p.photo(c.Request.Context(), rider)
	if err != nil || ref == "" {
		notFound()
		return
	}
	file, contentType, err := p.avatar.OpenAvatar(rider, ref)
	if err != nil {
		notFound()
		return
	}
	defer file.Close()
	if contentType != "image/jpeg" && contentType != "image/png" && contentType != "image/webp" {
		notFound()
		return
	}
	c.Header("Cache-Control", "private, max-age=3600")
	c.Header("X-Content-Type-Options", "nosniff")
	c.DataFromReader(http.StatusOK, -1, contentType, file, nil)
}

// RegisterPhotos mounts the signed chat photo route.
func RegisterPhotos(engine *gin.Engine, p *PhotoLinks) {
	if engine == nil || p == nil {
		return
	}
	engine.GET(PhotoPath+":rider", p.Serve)
}
