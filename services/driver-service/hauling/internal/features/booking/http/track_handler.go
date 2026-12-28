package bookinghttp

import (
	"context"
	"encoding/json"
	nethttp "net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
	"github.com/redis/go-redis/v9"

	bookingusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/usecases"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/livetrack"
)

// trackWriteTimeout bounds a single frame write so one wedged client cannot
// hold the relay goroutine open indefinitely.
const trackWriteTimeout = 5 * time.Second

// TrackHandler streams the assigned provider's live position to the customer
// watching a booking.
//
// This is the push half of live tracking. The REST snapshot at
// GET /customer/bookings/:id/location stays as the fallback: an app that
// cannot reach this socket keeps polling and still moves its map, just in
// coarser steps.
type TrackHandler struct {
	svc      *bookingusecases.BookingService
	tokens   *TrackTokens
	redis    *redis.Client
	upgrader websocket.Upgrader
}

func NewTrackHandler(
	svc *bookingusecases.BookingService,
	tokens *TrackTokens,
	redisClient *redis.Client,
) *TrackHandler {
	return &TrackHandler{
		svc:    svc,
		tokens: tokens,
		redis:  redisClient,
		upgrader: websocket.Upgrader{
			ReadBufferSize:  1024,
			WriteBufferSize: 1024,
			// The customer apps are native clients, not browsers, so there
			// is no meaningful Origin to police here; authorisation is the
			// booking-scoped track token plus the ownership check below.
			CheckOrigin: func(*nethttp.Request) bool { return true },
		},
	}
}

// StreamBookingTrack upgrades to a websocket carrying the assigned provider's
// position updates for one booking.
//
// Websocket clients cannot set headers on the handshake, so the caller
// presents ?token= minted by IssueTrackToken: short-lived and bound to one
// booking and customer, never the long-lived access token.
func (h *TrackHandler) StreamBookingTrack(c *gin.Context) {
	bookingID := c.Param("id")
	customerID, err := h.tokens.Verify(strings.TrimSpace(c.Query("token")), bookingID)
	if err != nil {
		httpx.Abort(c, apperrors.Unauthorized("Your tracking link has expired. Please reconnect.", nil))
		return
	}

	target, err := h.svc.ResolveTrackTarget(c.Request.Context(), bookingID, customerID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	if h.redis == nil {
		httpx.Abort(c, apperrors.Unavailable("Live tracking is unavailable.", nil))
		return
	}

	conn, err := h.upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		return
	}
	defer func() { _ = conn.Close() }()

	ctx, cancel := context.WithCancel(c.Request.Context())
	defer cancel()

	// Subscribe before reading the current position, so a fix landing between
	// the read and the subscribe is delivered rather than dropped.
	pubsub := livetrack.Subscribe(ctx, h.redis, availabilityrepositories.TrackingNamespace, target.ProviderID)
	defer func() { _ = pubsub.Close() }()

	h.writeCurrentPosition(ctx, conn, bookingID, customerID, target.ProviderID)

	// A reader is required for the connection to observe client-side closes;
	// inbound frames themselves are ignored, this stream is server to client.
	go drainClient(conn, cancel)

	messages := pubsub.Channel()
	for {
		select {
		case <-ctx.Done():
			return
		case msg, open := <-messages:
			if !open {
				return
			}
			_ = conn.SetWriteDeadline(time.Now().Add(trackWriteTimeout))
			if err := conn.WriteMessage(websocket.TextMessage, []byte(msg.Payload)); err != nil {
				return
			}
		}
	}
}

// IssueTrackToken mints a token for the live-track socket. It sits behind the
// customer bearer middleware and is granted only for the caller's own booking
// while a driver is actively assigned.
func (h *TrackHandler) IssueTrackToken(c *gin.Context) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}
	bookingID := c.Param("id")
	if _, err := h.svc.ResolveTrackTarget(c.Request.Context(), bookingID, claims.Subject); err != nil {
		httpx.Abort(c, err)
		return
	}
	token, expiresAt, err := h.tokens.Issue(bookingID, claims.Subject)
	if err != nil {
		httpx.Abort(c, apperrors.Unavailable("Live tracking is unavailable.", err))
		return
	}
	c.JSON(nethttp.StatusOK, gin.H{"success": true, "data": gin.H{"token": token, "expires_at": expiresAt}})
}

// writeCurrentPosition sends the last known fix immediately on connect, so the
// map has a vehicle to draw without waiting for the next report.
func (h *TrackHandler) writeCurrentPosition(ctx context.Context, conn *websocket.Conn, bookingID, customerID, providerID string) {
	_ = conn.SetWriteDeadline(time.Now().Add(trackWriteTimeout))

	location, err := h.svc.GetBookingLocation(ctx, bookingID, customerID)
	if err != nil || !location.Available {
		payload, marshalErr := json.Marshal(livetrack.OfflineUpdate(providerID))
		if marshalErr == nil {
			_ = conn.WriteMessage(websocket.TextMessage, payload)
		}
		return
	}

	payload, marshalErr := json.Marshal(livetrack.LocationUpdate(livetrack.Fix{
		EntityID:   providerID,
		Lat:        location.Lat,
		Lng:        location.Lng,
		Heading:    location.Heading,
		Speed:      location.Speed,
		Accuracy:   location.Accuracy,
		RecordedAt: time.Unix(location.UpdatedAt, 0).UTC(),
	}))
	if marshalErr == nil {
		_ = conn.WriteMessage(websocket.TextMessage, payload)
	}
}

// drainClient reads and discards inbound frames until the peer disconnects,
// then cancels the relay.
func drainClient(conn *websocket.Conn, cancel context.CancelFunc) {
	defer cancel()
	for {
		if _, _, err := conn.ReadMessage(); err != nil {
			return
		}
	}
}
