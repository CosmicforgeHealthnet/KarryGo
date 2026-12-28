package wallethttp

import (
	"context"
	"encoding/json"
	"log"
	nethttp "net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	walletusecases "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// DriverEventsPath is where driver-service delivers its outbox events (its
// DRIVER_EVENTS_PATH default).
const DriverEventsPath = "/internal/driver-events/v1/events"

// providerResolver finds the wallet identity a provider acts as.
type providerResolver interface {
	CanonicalProvider(ctx context.Context, providerType, providerID string) (string, string, error)
}

// canonicalProviderMiddleware makes a linked mode account act as its driver:
// once a taxi, dispatch or haulage account is part of a driver's combined
// wallet, its old token reads and withdraws from the combined wallet, the same
// as the driver token does. It runs after providerBearerMiddleware and fails
// closed: an unanswered lookup could show the wrong balance.
func canonicalProviderMiddleware(resolver providerResolver) gin.HandlerFunc {
	return func(c *gin.Context) {
		providerType, providerID := providerIdentity(c)
		resolvedType, resolvedID, err := resolver.CanonicalProvider(c.Request.Context(), providerType, providerID)
		if err != nil {
			httpx.Abort(c, apperrors.Unavailable("Your wallet is not available right now. Please try again shortly.", err))
			return
		}
		c.Set(providerTypeKey, resolvedType)
		c.Set(providerIDKey, resolvedID)
		c.Next()
	}
}

// driverLinker combines a mode account into a driver's wallet.
type driverLinker interface {
	LinkDriverAccount(ctx context.Context, input walletusecases.LinkDriverInput) (walletrepositories.DriverLinkResult, error)
}

// RegisterDriverEventRoutes mounts driver-service's event ingress at the root
// (driver-service posts to <wallet origin><DriverEventsPath>). Only
// driver-service, HMAC-signed, may call it.
func RegisterDriverEventRoutes(router gin.IRoutes, linker driverLinker, serviceSecrets serviceauth.Secrets) {
	router.POST(DriverEventsPath,
		serviceauth.Middleware(serviceauth.NewVerifier(serviceSecrets, 5*time.Minute)),
		driverEventsHandler(linker))
}

func driverEventsHandler(linker driverLinker) gin.HandlerFunc {
	return func(c *gin.Context) {
		fail := func(err error) {
			httpx.RespondError(c, err)
			c.Abort()
		}
		if serviceCaller(c) != walletusecases.DriverEventProducer {
			fail(apperrors.Forbidden("Service is not allowed to call this endpoint.", nil))
			return
		}
		var envelope outbox.Envelope
		if err := c.ShouldBindJSON(&envelope); err != nil {
			fail(apperrors.BadRequest("Request body is invalid.", err))
			return
		}
		if envelope.Producer != walletusecases.DriverEventProducer {
			fail(apperrors.Forbidden("Only driver-service announces driver events.", nil))
			return
		}
		if envelope.EventType != walletusecases.EventDriverLinked {
			// Events this service does not use are acknowledged, so they are
			// not retried for ever.
			respond(c, nethttp.StatusAccepted, gin.H{"event_id": envelope.EventID, "handled": false})
			return
		}
		var input walletusecases.LinkDriverInput
		if err := json.Unmarshal(envelope.Payload, &input); err != nil {
			fail(apperrors.BadRequest("Event payload is invalid.", err))
			return
		}
		input.SourceEventID = strings.TrimSpace(envelope.EventID)
		result, err := linker.LinkDriverAccount(c.Request.Context(), input)
		if err != nil {
			if appErr := apperrors.From(err); appErr != nil && appErr.Code == apperrors.CodeConflict {
				// Permanent: the account belongs to another driver's wallet. The
				// publisher treats 409 as delivered, so log it for follow-up.
				log.Printf("payment-wallet: driver link refused event=%s driver=%s %s:%s: %v",
					input.SourceEventID, input.DriverID, input.ProviderType, input.ProviderID, err)
			}
			fail(err)
			return
		}
		if result.Created {
			log.Printf("payment-wallet: combined %s:%s into driver wallet %s (moved=%v bank_accounts=%d withdrawals=%d pin=%s)",
				result.ProviderType, result.ProviderID, result.DriverID, result.MovedKobo,
				result.BankAccountsMoved, result.WithdrawalsMoved, result.PinKept)
		}
		respondOK(c, result)
	}
}
