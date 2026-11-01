package wallethttp

import (
	nethttp "net/http"
	"strconv"

	"github.com/gin-gonic/gin"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletusecases "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

// customerOwner resolves the payout owner from the customer bearer token.
// Customer bank accounts, PINs and withdrawals share the provider tables under
// owner type "customer", so the provider usecases serve both.
func customerOwner(c *gin.Context) (string, string, bool) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok || claims.Subject == "" {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return "", "", false
	}
	return walletmodels.WithdrawalOwnerCustomer, claims.Subject, true
}

func (h *Handler) CustomerListBankAccounts(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	result, err := h.service.ListBankAccounts(c.Request.Context(), ownerType, ownerID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{"bank_accounts": result})
}

func (h *Handler) CustomerRegisterBankAccount(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	var request registerBankAccountRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	result, err := h.service.RegisterBankAccount(c.Request.Context(), walletusecases.RegisterBankAccountInput{
		ProviderType:  ownerType,
		ProviderID:    ownerID,
		BankCode:      request.BankCode,
		BankName:      request.BankName,
		AccountNumber: request.AccountNumber,
		Currency:      request.Currency,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respond(c, nethttp.StatusCreated, result)
}

func (h *Handler) CustomerDeleteBankAccount(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	if err := h.service.DeleteBankAccount(c.Request.Context(), ownerType, ownerID, c.Param("id")); err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{"deleted": true})
}

func (h *Handler) CustomerSetDefaultBankAccount(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	result, err := h.service.SetDefaultBankAccount(c.Request.Context(), ownerType, ownerID, c.Param("id"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, result)
}

func (h *Handler) CustomerRequestWithdrawal(c *gin.Context) {
	_, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	var request withdrawalRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	result, err := h.service.RequestCustomerWithdrawal(c.Request.Context(), walletusecases.CustomerWithdrawalInput{
		CustomerID:     ownerID,
		BankAccountID:  request.BankAccountID,
		AmountKobo:     request.AmountKobo,
		Currency:       request.Currency,
		IdempotencyKey: request.IdempotencyKey,
		Pin:            request.Pin,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respond(c, nethttp.StatusCreated, result)
}

func (h *Handler) CustomerListWithdrawals(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	limit, _ := strconv.Atoi(c.Query("limit"))
	result, err := h.service.ListWithdrawals(c.Request.Context(), ownerType, ownerID, limit)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{"withdrawals": result})
}

func (h *Handler) CustomerTransactionPinStatus(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	pinSet, err := h.service.TransactionPinStatus(c.Request.Context(), ownerType, ownerID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{"pin_set": pinSet})
}

func (h *Handler) CustomerSetTransactionPin(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	var request setPinRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	if err := h.service.SetTransactionPin(c.Request.Context(), ownerType, ownerID, request.Pin); err != nil {
		httpx.Abort(c, err)
		return
	}
	respond(c, nethttp.StatusCreated, gin.H{"pin_set": true})
}

func (h *Handler) CustomerChangeTransactionPin(c *gin.Context) {
	ownerType, ownerID, ok := customerOwner(c)
	if !ok {
		return
	}
	var request changePinRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	if err := h.service.ChangeTransactionPin(c.Request.Context(), ownerType, ownerID, request.CurrentPin, request.NewPin); err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{"pin_set": true})
}
