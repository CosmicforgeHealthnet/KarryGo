package wallethttp

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	nethttp "net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	walletusecases "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

type fakeResolver struct {
	links map[string][2]string
	err   error
}

func (f fakeResolver) CanonicalProvider(_ context.Context, providerType, providerID string) (string, string, error) {
	if f.err != nil {
		return "", "", f.err
	}
	if to, ok := f.links[providerType+":"+providerID]; ok {
		return to[0], to[1], nil
	}
	return providerType, providerID, nil
}

func identityRouter(secrets map[string][]byte, resolver providerResolver) *gin.Engine {
	router := gin.New()
	router.Use(httpx.ErrorHandler())
	router.GET("/provider/earnings", providerBearerMiddleware(secrets), canonicalProviderMiddleware(resolver), func(c *gin.Context) {
		providerType, providerID := providerIdentity(c)
		c.JSON(nethttp.StatusOK, gin.H{"provider_type": providerType, "provider_id": providerID})
	})
	return router
}

func identityOf(t *testing.T, router *gin.Engine, token string) (int, map[string]string) {
	t.Helper()
	req := httptest.NewRequest(nethttp.MethodGet, "/provider/earnings", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	body := map[string]string{}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	return rec.Code, body
}

func TestDriverTokenReachesTheDriverWallet(t *testing.T) {
	secrets := map[string][]byte{"taxi": []byte("taxi-secret"), "driver": []byte("driver-secret")}
	router := identityRouter(secrets, fakeResolver{links: map[string][2]string{"taxi:tx-1": {"driver", "drv-1"}}})

	code, body := identityOf(t, router, providerToken(t, secrets["driver"], "drv-1", "driver", "driver"))
	if code != nethttp.StatusOK || body["provider_type"] != "driver" || body["provider_id"] != "drv-1" {
		t.Fatalf("driver token: %d %v", code, body)
	}
	// A linked taxi token acts as its driver.
	code, body = identityOf(t, router, providerToken(t, secrets["taxi"], "tx-1", "taxi_provider", "taxi"))
	if code != nethttp.StatusOK || body["provider_type"] != "driver" || body["provider_id"] != "drv-1" {
		t.Fatalf("linked taxi token: %d %v", code, body)
	}
	// An unlinked one keeps its own wallet.
	code, body = identityOf(t, router, providerToken(t, secrets["taxi"], "tx-2", "taxi_provider", "taxi"))
	if code != nethttp.StatusOK || body["provider_type"] != "taxi" || body["provider_id"] != "tx-2" {
		t.Fatalf("unlinked taxi token: %d %v", code, body)
	}
}

func TestCanonicalProviderFailsClosed(t *testing.T) {
	secrets := map[string][]byte{"taxi": []byte("taxi-secret")}
	router := identityRouter(secrets, fakeResolver{err: errors.New("db down")})
	if code, _ := identityOf(t, router, providerToken(t, secrets["taxi"], "tx-1", "taxi_provider", "taxi")); code != nethttp.StatusServiceUnavailable {
		t.Fatalf("lookup failure = %d, want 503", code)
	}
}

type fakeLinker struct {
	calls []walletusecases.LinkDriverInput
	err   error
}

func (f *fakeLinker) LinkDriverAccount(_ context.Context, input walletusecases.LinkDriverInput) (walletrepositories.DriverLinkResult, error) {
	f.calls = append(f.calls, input)
	if f.err != nil {
		return walletrepositories.DriverLinkResult{}, f.err
	}
	return walletrepositories.DriverLinkResult{DriverID: input.DriverID, Created: true}, nil
}

const driverEventsSecret = "driver-events-secret"

func postDriverEvent(t *testing.T, linker driverLinker, caller, secret string, envelope outbox.Envelope) *httptest.ResponseRecorder {
	t.Helper()
	router := gin.New()
	router.Use(httpx.ErrorHandler())
	RegisterDriverEventRoutes(router, linker, serviceauth.Secrets{
		"driver-service": []byte(driverEventsSecret), "vendor-service": []byte("vendor-secret"),
	})
	body, err := json.Marshal(envelope)
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(nethttp.MethodPost, DriverEventsPath, bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if err := serviceauth.SignRequest(req, caller, []byte(secret), body, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec
}

func linkedEnvelope(t *testing.T, producer string) outbox.Envelope {
	t.Helper()
	envelope, err := outbox.NewEnvelope(producer, walletusecases.EventDriverLinked, "driver", "drv-1", 1, map[string]any{
		"driver_id": "drv-1", "service_line": "hauling", "provider_type": "truck_provider", "provider_id": "trk-1",
		"linked_by": "sign_in", "linked_at": time.Now().UTC(),
	})
	if err != nil {
		t.Fatal(err)
	}
	return envelope
}

func TestDriverEventsLinksTheAccount(t *testing.T) {
	linker := &fakeLinker{}
	envelope := linkedEnvelope(t, "driver-service")
	rec := postDriverEvent(t, linker, "driver-service", driverEventsSecret, envelope)
	if rec.Code != nethttp.StatusOK || len(linker.calls) != 1 {
		t.Fatalf("status=%d calls=%d body=%s", rec.Code, len(linker.calls), rec.Body)
	}
	call := linker.calls[0]
	if call.DriverID != "drv-1" || call.ProviderType != "truck_provider" || call.ProviderID != "trk-1" || call.SourceEventID != envelope.EventID {
		t.Fatalf("link input = %+v", call)
	}
}

func TestDriverEventsRefusesOtherCallers(t *testing.T) {
	linker := &fakeLinker{}
	// Another trusted service, correctly signed, still may not link wallets.
	if rec := postDriverEvent(t, linker, "vendor-service", "vendor-secret", linkedEnvelope(t, "driver-service")); rec.Code != nethttp.StatusForbidden {
		t.Fatalf("vendor-service caller = %d", rec.Code)
	}
	if rec := postDriverEvent(t, linker, "driver-service", "wrong-secret", linkedEnvelope(t, "driver-service")); rec.Code != nethttp.StatusUnauthorized {
		t.Fatalf("bad signature = %d", rec.Code)
	}
	if rec := postDriverEvent(t, linker, "driver-service", driverEventsSecret, linkedEnvelope(t, "vendor-service")); rec.Code != nethttp.StatusForbidden {
		t.Fatalf("foreign producer = %d", rec.Code)
	}
	if len(linker.calls) != 0 {
		t.Fatalf("linked %d times", len(linker.calls))
	}
}

func TestDriverEventsAcknowledgesOtherEvents(t *testing.T) {
	linker := &fakeLinker{}
	envelope, err := outbox.NewEnvelope("driver-service", "identity.driver.renamed.v1", "driver", "drv-1", 1, map[string]any{})
	if err != nil {
		t.Fatal(err)
	}
	if rec := postDriverEvent(t, linker, "driver-service", driverEventsSecret, envelope); rec.Code != nethttp.StatusAccepted || len(linker.calls) != 0 {
		t.Fatalf("other event = %d, calls %d", rec.Code, len(linker.calls))
	}
}

func TestDriverEventsConflictIsFinal(t *testing.T) {
	// 409 is what the outbox publisher treats as delivered, so an account
	// that belongs to another driver is not retried for ever.
	linker := &fakeLinker{err: apperrors.Conflict("This account is already part of another driver's wallet.", nil)}
	if rec := postDriverEvent(t, linker, "driver-service", driverEventsSecret, linkedEnvelope(t, "driver-service")); rec.Code != nethttp.StatusConflict {
		t.Fatalf("conflict = %d", rec.Code)
	}
}
