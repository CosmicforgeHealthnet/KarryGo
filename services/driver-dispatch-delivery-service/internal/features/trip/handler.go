package trip

import (
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/apiresponse"
	authhttp "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/http"
	authmodels "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/models"
	authusecases "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/auth/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

type Handler struct {
	service *Service
}

func NewHandler(service *Service) *Handler {
	return &Handler{service: service}
}

func RegisterRoutes(engine *gin.Engine, tokens *authusecases.TokenUsecase, handler *Handler) {
	trips := engine.Group("/api/v1/provider/trips")
	trips.Use(authhttp.DispatchRiderAuthRequired(tokens), requireDispatchProviderRole())
	trips.GET("", handler.ListTrips)
	trips.GET("/active", handler.GetActiveTrip)
	trips.GET("/:id", handler.GetTrip)
	trips.POST("/:id/arrived", handler.MarkArrived)
	trips.GET("/:id/pickup-credential", handler.GetPickupCredential)
	trips.POST("/:id/pickup-credential/resend", handler.ResendPickupCredential)
	trips.POST("/:id/start", handler.StartTrip)
	trips.POST("/:id/proof", handler.SubmitProof)
	trips.GET("/:id/proof", handler.GetProof)
	trips.GET("/:id/proof/:kind", handler.GetProofFile)
	trips.POST("/:id/complete", handler.CompleteTrip)
	trips.POST("/:id/cancel", handler.CancelTrip)
	trips.POST("/:id/rate-customer", handler.RateCustomer)
	// WP6.3–6.4: the two authoritative delivery outcomes.
	trips.POST("/:id/recipient-confirmation", handler.ConfirmRecipient)
	trips.GET("/:id/recipient-confirmation", handler.GetRecipientConfirmation)
	trips.POST("/:id/fail", handler.FailDelivery)
}

// confirmRecipientRequest is the JSON body for
// POST /api/v1/provider/trips/:id/recipient-confirmation.
//
// recipient_contact is compared against the booking's expected receiver and
// then discarded. It is never stored and never published.
type confirmRecipientRequest struct {
	VerificationMethod    string `json:"verification_method"`
	RecipientContact      string `json:"recipient_contact"`
	ExpectedSourceVersion int64  `json:"expected_source_version"`
}

// ConfirmRecipient records the authoritative recipient confirmation.
func (h *Handler) ConfirmRecipient(c *gin.Context) {
	var body confirmRecipientRequest
	if err := c.ShouldBindJSON(&body); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	idempotencyKey := c.GetHeader("Idempotency-Key")
	if idempotencyKey == "" {
		httpx.Abort(c, apperrors.BadRequest("An Idempotency-Key header is required.", nil))
		return
	}

	result, err := h.service.ConfirmRecipient(c.Request.Context(), ConfirmRecipientInput{
		TripID:                c.Param("id"),
		ProviderID:            authhttp.DispatchRiderID(c),
		VerificationMethod:    body.VerificationMethod,
		RecipientContact:      body.RecipientContact,
		ExpectedSourceVersion: body.ExpectedSourceVersion,
		IdempotencyKey:        idempotencyKey,
		CorrelationID:         c.GetHeader("X-Correlation-ID"),
		CausationID:           c.GetHeader("X-Causation-ID"),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Recipient confirmation recorded.", result)
}

// GetRecipientConfirmation returns the provider's own confirmation record.
func (h *Handler) GetRecipientConfirmation(c *gin.Context) {
	result, err := h.service.GetRecipientConfirmation(c.Request.Context(),
		c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Recipient confirmation loaded.", result)
}

// failDeliveryRequest is the JSON body for POST /api/v1/provider/trips/:id/fail.
//
// There is no retry_eligible field, and there must never be one: the server
// derives it from the reason so a caller cannot decide its own consequences.
type failDeliveryRequest struct {
	ReasonCode            string `json:"reason_code"`
	OperatorNotes         string `json:"operator_notes"`
	AttemptReference      string `json:"attempt_reference"`
	IncidentReference     string `json:"incident_reference"`
	ExpectedSourceVersion int64  `json:"expected_source_version"`
}

// FailDelivery records the authoritative delivery failure.
func (h *Handler) FailDelivery(c *gin.Context) {
	var body failDeliveryRequest
	if err := c.ShouldBindJSON(&body); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	idempotencyKey := c.GetHeader("Idempotency-Key")
	if idempotencyKey == "" {
		httpx.Abort(c, apperrors.BadRequest("An Idempotency-Key header is required.", nil))
		return
	}

	result, err := h.service.FailDelivery(c.Request.Context(), FailDeliveryInput{
		TripID:                c.Param("id"),
		ProviderID:            authhttp.DispatchRiderID(c),
		ReasonCode:            body.ReasonCode,
		OperatorNotes:         body.OperatorNotes,
		AttemptReference:      body.AttemptReference,
		IncidentReference:     body.IncidentReference,
		ExpectedSourceVersion: body.ExpectedSourceVersion,
		IdempotencyKey:        idempotencyKey,
		CorrelationID:         c.GetHeader("X-Correlation-ID"),
		CausationID:           c.GetHeader("X-Causation-ID"),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Delivery failure recorded.", result)
}

func (h *Handler) ListTrips(c *gin.Context) {
	page, err := positiveIntQuery(c, "page", 1, 0)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	limit, err := positiveIntQuery(c, "limit", 20, 50)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	var dates [2]*time.Time
	for i, key := range []string{"created_from", "created_before"} {
		if raw := strings.TrimSpace(c.Query(key)); raw != "" {
			parsed, parseErr := time.Parse(time.RFC3339Nano, raw)
			if parseErr != nil {
				httpx.Abort(c, validationError(key, "Use an RFC3339 timestamp with timezone."))
				return
			}
			dates[i] = &parsed
		}
	}
	result, err := h.service.ListProviderTrips(c.Request.Context(), authhttp.DispatchRiderID(c), ListTripsOptions{
		CreatedFrom: dates[0], CreatedBefore: dates[1],
		Status: TripStatus(strings.TrimSpace(c.Query("status"))), Limit: limit, Offset: (page - 1) * limit,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Trips loaded.", result)
}

func (h *Handler) GetActiveTrip(c *gin.Context) {
	result, err := h.service.GetProviderActiveTrip(c.Request.Context(), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Active trip loaded.", result)
}

func (h *Handler) GetTrip(c *gin.Context) {
	result, err := h.service.GetProviderTripDetail(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Trip loaded.", result)
}

func positiveIntQuery(c *gin.Context, key string, fallback, max int) (int, error) {
	raw := strings.TrimSpace(c.Query(key))
	if raw == "" {
		return fallback, nil
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value < 1 || (max > 0 && value > max) {
		message := "Must be a positive integer."
		if max > 0 {
			message = "Must be between 1 and " + strconv.Itoa(max) + "."
		}
		return 0, validationError(key, message)
	}
	return value, nil
}

func (h *Handler) GetProof(c *gin.Context) {
	result, err := h.service.GetProviderProof(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Delivery proof loaded.", result)
}

// MarkArrived — Phase 7F: provider has reached the pickup location.
func (h *Handler) MarkArrived(c *gin.Context) {
	result, err := h.service.MarkArrived(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, result.Message, result)
}

// GetPickupCredential returns the rider's own pickup credential for
// redisplay (e.g. after navigating away from the arrived-at-pickup screen).
func (h *Handler) GetPickupCredential(c *gin.Context) {
	view, err := h.service.GetPickupCredential(c.Request.Context(), authhttp.DispatchRiderID(c), c.Param("id"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Pickup credential loaded.", view)
}

// ResendPickupCredential regenerates the rider's own pickup credential.
func (h *Handler) ResendPickupCredential(c *gin.Context) {
	view, err := h.service.ResendPickupCredential(c.Request.Context(), authhttp.DispatchRiderID(c), c.Param("id"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "A new pickup code was generated.", view)
}

// StartTrip — Phase 7G: provider has collected the package and is heading to destination.
func (h *Handler) StartTrip(c *gin.Context) {
	result, err := h.service.StartTrip(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Delivery started. Head to the drop-off location.", result)
}

// SubmitProof — Phase 7H: multipart proof of delivery upload.
func (h *Handler) SubmitProof(c *gin.Context) {
	if err := c.Request.ParseMultipartForm(12 << 20); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Failed to parse multipart form.", err))
		return
	}
	photoFile, photoHeader, photoErr := c.Request.FormFile("delivery_photo")
	if photoErr != nil {
		if photoErr == http.ErrMissingFile {
			httpx.Abort(c, validationError("delivery_photo", "Delivery photo is required."))
		} else {
			httpx.Abort(c, apperrors.BadRequest("Failed to read delivery photo.", photoErr))
		}
		return
	}
	defer photoFile.Close()

	sigFile, sigHeader, sigErr := c.Request.FormFile("signature")
	if sigErr != nil {
		if sigErr == http.ErrMissingFile {
			httpx.Abort(c, validationError("signature", "Signature is required."))
		} else {
			httpx.Abort(c, apperrors.BadRequest("Failed to read signature.", sigErr))
		}
		return
	}
	defer sigFile.Close()

	result, err := h.service.SubmitProof(c.Request.Context(), ProofSubmitInput{
		TripID:        c.Param("id"),
		ProviderID:    authhttp.DispatchRiderID(c),
		ReceiverName:  c.Request.FormValue("receiver_name"),
		ReceiverPhone: c.Request.FormValue("receiver_phone"),
		Code:          c.Request.FormValue("code"),
		PhotoFile:     photoFile,
		PhotoHeader:   photoHeader,
		SigFile:       sigFile,
		SigHeader:     sigHeader,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusCreated, result.Message, result)
}

// CompleteTrip — Phase 7J: finalize delivery after proof submission.
func (h *Handler) CompleteTrip(c *gin.Context) {
	result, err := h.service.CompleteTrip(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, result.Message, result)
}

// CancelTrip — Phase 7K: provider cancels a trip with a reason code.
func (h *Handler) CancelTrip(c *gin.Context) {
	var req CancelRequest
	_ = c.ShouldBindJSON(&req) // Body is optional-shaped; service validates reason_code.
	result, err := h.service.CancelTrip(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c), req)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusOK, "Trip cancelled.", result)
}

// RateCustomer handles POST /api/v1/provider/trips/:id/rate-customer.
func (h *Handler) RateCustomer(c *gin.Context) {
	var req RateCustomerInput
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "score", Message: "Invalid request body."},
		}))
		return
	}
	result, err := h.service.RateCustomer(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c), req)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	apiresponse.RespondSuccess(c, http.StatusCreated, "Customer rated successfully.", result)
}

func (h *Handler) foundationAction(c *gin.Context) {
	if err := h.service.FoundationOperation(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c)); err != nil {
		httpx.Abort(c, err)
		return
	}
}

func requireDispatchProviderRole() gin.HandlerFunc {
	return func(c *gin.Context) {
		if authhttp.Role(c) != authmodels.RoleDispatchProvider {
			httpx.Abort(c, apperrors.Forbidden("This route is only available to dispatch providers.", nil))
			return
		}
		c.Next()
	}
}

func (h *Handler) GetProofFile(c *gin.Context) {
	file, contentType, err := h.service.OpenProviderProof(c.Request.Context(), c.Param("id"), authhttp.DispatchRiderID(c), c.Param("kind"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	defer file.Close()
	c.Header("Cache-Control", "private, no-store")
	c.Header("X-Content-Type-Options", "nosniff")
	c.DataFromReader(http.StatusOK, -1, contentType, file, nil)
}
