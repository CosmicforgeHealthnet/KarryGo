package usecases

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/approvalgate"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// CreateInvoice creates a draft invoice for a customer of the organization.
func (s *Service) CreateInvoice(ctx context.Context, t tenant.Context, in models.InvoiceInput) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return nil, err
	}
	if !branchAllowed(t, in.BranchID) {
		return nil, apperrors.Forbidden("Branch access is denied.", nil)
	}
	totals, err := models.CalculateInvoice(in)
	if err != nil {
		return nil, err
	}
	id := ids.New("inv")
	err = s.tx(ctx, func(tx pgx.Tx) error {
		exists, err := s.o.Store.CustomerExists(ctx, tx, t.OrganizationID, in.CustomerID)
		if err != nil {
			return err
		}
		if !exists {
			return apperrors.Validation("Customer does not belong to this organization.", nil)
		}
		if in.ContractID != "" {
			if exists, err = s.o.Store.ContractExists(ctx, tx, t.OrganizationID, in.ContractID); err != nil {
				return err
			}
			if !exists {
				return apperrors.Validation("Contract does not belong to this organization.", nil)
			}
		}
		if in.QuotationID != "" {
			if exists, err = s.o.Store.QuotationExists(ctx, tx, t.OrganizationID, in.QuotationID); err != nil {
				return err
			}
			if !exists {
				return apperrors.Validation("Quotation does not belong to this organization.", nil)
			}
		}
		if err := s.o.Store.InsertInvoice(ctx, tx, id, t.OrganizationID, t.ActorID, in, totals); err != nil {
			return err
		}
		if err := s.o.Store.InsertInvoiceLines(ctx, tx, t.OrganizationID, id, totals.Lines); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "invoice.created.v1", "invoice", id, 1, map[string]any{"invoiceId": id, "currency": totals.Currency, "subtotalMinor": totals.Subtotal, "taxTotalMinor": totals.Tax, "totalMinor": totals.Total})
	})
	if err != nil {
		return nil, err
	}
	return s.GetInvoice(ctx, t, id)
}

// GetInvoice reads an invoice in the caller's branch scope.
func (s *Service) GetInvoice(ctx context.Context, t tenant.Context, id string) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, false); err != nil {
		return nil, err
	}
	v, err := s.o.Store.GetInvoice(ctx, t.OrganizationID, id)
	if err != nil {
		return nil, err
	}
	branch, _ := v["branch_id"].(string)
	if !branchAllowed(t, branch) {
		return nil, apperrors.NotFound("Resource not found.", nil)
	}
	return v, nil
}

// ListInvoices lists invoices in the caller's branch scope.
func (s *Service) ListInvoices(ctx context.Context, t tenant.Context) ([]map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, false); err != nil {
		return nil, err
	}
	return s.o.Store.ListInvoices(ctx, t.OrganizationID, t.PermittedBranchIDs)
}

// UpdateInvoice rewrites a draft invoice at the expected version.
func (s *Service) UpdateInvoice(ctx context.Context, t tenant.Context, id string, in models.InvoiceInput) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return nil, err
	}
	if err := expectedRequired(in.ExpectedVersion); err != nil {
		return nil, err
	}
	totals, err := models.CalculateInvoice(in)
	if err != nil {
		return nil, err
	}
	err = s.tx(ctx, func(tx pgx.Tx) error {
		state, err := s.o.Store.LockInvoice(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if !branchAllowed(t, state.Branch) {
			return apperrors.NotFound("Resource not found.", nil)
		}
		if state.Version != in.ExpectedVersion {
			return apperrors.Conflict("Invoice version changed.", nil)
		}
		if state.Status != "DRAFT" && state.Status != "PENDING_APPROVAL" {
			return apperrors.Conflict("Only draft invoices may be edited.", nil)
		}
		if err := s.o.Store.DeleteInvoiceLines(ctx, tx, t.OrganizationID, id); err != nil {
			return err
		}
		if err := s.o.Store.InsertInvoiceLines(ctx, tx, t.OrganizationID, id, totals.Lines); err != nil {
			return err
		}
		newVersion, err := s.o.Store.UpdateInvoiceTotals(ctx, tx, t.OrganizationID, id, totals, in.DueDate)
		if err != nil {
			return err
		}
		return s.record(ctx, tx, t, "invoice.updated.v1", "invoice", id, newVersion, map[string]any{"invoiceId": id, "currency": totals.Currency, "totalMinor": totals.Total})
	})
	if err != nil {
		return nil, err
	}
	return s.GetInvoice(ctx, t, id)
}

func (s *Service) invoiceCommand(ctx context.Context, t tenant.Context, id, command string, expected int64) (map[string]any, error) {
	return s.invoiceCommandWith(ctx, t, id, command, expected, "")
}

// invoiceCommandWith applies one Section 58.9 command inside one
// transaction: row lock, version check, state check, self-approval rule,
// status history, audit and outbox event.
func (s *Service) invoiceCommandWith(ctx context.Context, t tenant.Context, id, command string, expected int64, reason string) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return nil, err
	}
	if err := expectedRequired(expected); err != nil {
		return nil, err
	}
	if command == "reject" && strings.TrimSpace(reason) == "" {
		return nil, apperrors.Validation("A rejection reason is required.", nil)
	}
	err := s.tx(ctx, func(tx pgx.Tx) error {
		state, err := s.o.Store.LockInvoice(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if state.Version != expected {
			return apperrors.Conflict("Invoice version changed.", nil)
		}
		if command == "issue" {
			if err := s.ensurePostingPeriodOpen(ctx, tx, t.OrganizationID, s.o.Now()); err != nil {
				return err
			}
		}
		if command == "cancel" && models.InvoiceRequiresVoid(state.Status) {
			return errorcodes.Conflict(errorcodes.ApprovalRequired, "An issued invoice is voided with an approved INVOICE_VOID request.")
		}
		newStatus, err := models.NextInvoiceStatus(state.Status, command)
		if err != nil {
			return err
		}
		// Section 58.9: the person who raised or submitted an invoice never
		// approves or rejects it.
		if (command == "approve" || command == "reject") && (t.ActorID == state.SubmittedBy || t.ActorID == state.CreatedBy) {
			return errorcodes.Forbidden(errorcodes.ApprovalSelfDecisionForbidden, "You cannot approve or reject an invoice you raised or submitted.")
		}
		newVersion, err := s.o.Store.SetInvoiceStatus(ctx, tx, t.OrganizationID, id, models.InvoiceStatusChange{
			PreviousStatus: state.Status, NewStatus: newStatus, Command: command,
			ActorType: string(t.ActorType), ActorID: t.ActorID, Reason: reason,
		})
		if err != nil {
			return err
		}
		if command == "issue" {
			snapshot, err := s.o.Store.InvoiceSnapshot(ctx, tx, t.OrganizationID, id)
			if err != nil {
				return err
			}
			if err := s.o.Store.InsertInvoiceSnapshot(ctx, tx, t.OrganizationID, id, newVersion, snapshot, t.ActorID); err != nil {
				return err
			}
			if err := s.o.Store.InsertReceivable(ctx, tx, t.OrganizationID, id, state.Total, state.Currency, state.Due); err != nil {
				return err
			}
			if err := s.record(ctx, tx, t, "receivable.created.v1", "invoice", id, newVersion, map[string]any{"invoiceId": id, "currency": state.Currency, "amountMinor": state.Total}); err != nil {
				return err
			}
		}
		return s.record(ctx, tx, t, models.InvoiceCommandEvent(command), "invoice", id, newVersion, map[string]any{"invoiceId": id, "status": newStatus, "previousStatus": state.Status, "currency": state.Currency, "totalMinor": state.Total, "reason": reason})
	})
	if err != nil {
		return nil, err
	}
	return s.GetInvoice(ctx, t, id)
}

// SubmitInvoice moves a draft or rejected invoice to PENDING_APPROVAL
// (spec 58.9).
func (s *Service) SubmitInvoice(ctx context.Context, t tenant.Context, id string, v int64) (map[string]any, error) {
	return s.invoiceCommand(ctx, t, id, "submit", v)
}

// ApproveInvoice approves an invoice pending approval. The approver must not
// be the person who raised or submitted it.
func (s *Service) ApproveInvoice(ctx context.Context, t tenant.Context, id string, v int64) (map[string]any, error) {
	return s.invoiceCommand(ctx, t, id, "approve", v)
}

// RejectInvoice rejects an invoice pending approval; it may be corrected and
// resubmitted.
func (s *Service) RejectInvoice(ctx context.Context, t tenant.Context, id string, v int64, reason string) (map[string]any, error) {
	return s.invoiceCommandWith(ctx, t, id, "reject", v, strings.TrimSpace(reason))
}

// IssueInvoice issues an approved invoice and opens its receivable.
func (s *Service) IssueInvoice(ctx context.Context, t tenant.Context, id string, v int64) (map[string]any, error) {
	return s.invoiceCommand(ctx, t, id, "issue", v)
}

// InvoiceVoidOperationType names the approval policy for voiding an invoice.
const InvoiceVoidOperationType = "INVOICE_VOID"

// SetApprovals binds the approval framework used to void invoices.
func (s *Service) SetApprovals(p approvalgate.Port) { s.o.Approvals = p }

// CancelInvoice cancels an invoice that is not yet issued. Cancelling an
// issued or overdue invoice is a void (Section 58.9): without an approval it
// raises an INVOICE_VOID approval request; with an approved request it moves
// the invoice to VOIDED, issues a reversal credit note for the outstanding
// amount and reverses the receivable. A part-paid invoice cannot be voided.
func (s *Service) CancelInvoice(ctx context.Context, t tenant.Context, id string, in models.InvoiceCancelInput) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return nil, err
	}
	current, err := s.GetInvoice(ctx, t, id)
	if err != nil {
		return nil, err
	}
	status, _ := current["status"].(string)
	if !models.InvoiceRequiresVoid(status) {
		return s.invoiceCommandWith(ctx, t, id, "cancel", in.ExpectedVersion, strings.TrimSpace(in.Reason))
	}
	return s.voidInvoice(ctx, t, id, in)
}

func (s *Service) voidInvoice(ctx context.Context, t tenant.Context, id string, in models.InvoiceCancelInput) (map[string]any, error) {
	if err := expectedRequired(in.ExpectedVersion); err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		return nil, apperrors.Validation("A reason is required to void an invoice.", nil)
	}
	if s.o.Approvals == nil {
		return nil, errorcodes.Conflict(errorcodes.ApprovalRequired, "Voiding an issued invoice requires approval, and no approval framework is configured.")
	}
	// A void rewrites revenue of the issue period: refuse it up front when
	// that period is closed rather than raising an approval that can never
	// execute (spec 64.5, X2).
	if err := s.ensureInvoicePeriodOpen(ctx, nil, t.OrganizationID, id); err != nil {
		return nil, err
	}
	payload := map[string]any{"invoiceId": id, "action": "VOID", "reason": in.Reason}
	if strings.TrimSpace(in.ApprovalRequestID) == "" {
		requestID, err := s.o.Approvals.Request(ctx, approvalgate.RequestInput{
			OrganizationID: t.OrganizationID, OrganizationUserID: t.OrganizationUserID,
			ResourceType: "invoice", ResourceID: id, Action: "VOID", OperationType: InvoiceVoidOperationType,
			Payload: payload, ExpectedSubjectVersion: in.ExpectedVersion,
			IdempotencyKey: fmt.Sprintf("invoice-void:%s:%d", id, in.ExpectedVersion), CorrelationID: t.CorrelationID,
		})
		if err != nil {
			return nil, err
		}
		out, err := s.GetInvoice(ctx, t, id)
		if err != nil {
			return nil, err
		}
		out["approvalRequestId"] = requestID
		out["approvalStatus"] = "PENDING"
		return out, nil
	}
	if err := s.o.Approvals.RequireApproved(ctx, t.OrganizationID, in.ApprovalRequestID, payload); err != nil {
		return nil, err
	}
	noteID := ids.New("crn")
	err := s.tx(ctx, func(tx pgx.Tx) error {
		state, err := s.o.Store.LockInvoice(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if state.Version != in.ExpectedVersion {
			return apperrors.Conflict("Invoice version changed.", nil)
		}
		if err := s.ensureInvoicePeriodOpen(ctx, tx, t.OrganizationID, id); err != nil {
			return err
		}
		if err := s.ensurePostingPeriodOpen(ctx, tx, t.OrganizationID, s.o.Now()); err != nil {
			return err
		}
		newStatus, err := models.NextInvoiceStatus(state.Status, "void")
		if err != nil {
			return err
		}
		receivable, err := s.o.Store.LockReceivable(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if receivable.Paid > 0 {
			return apperrors.Conflict("A part-paid invoice cannot be voided; paid value requires an authoritative refund workflow.", nil)
		}
		if receivable.Outstanding > 0 {
			if err := s.o.Store.InsertCreditNote(ctx, tx, noteID, t.OrganizationID, id, state.Currency, receivable.Outstanding, json.RawMessage("[]"), "VOID: "+in.Reason, t.ActorID); err != nil {
				return err
			}
		}
		if err := s.o.Store.AdjustReceivable(ctx, tx, t.OrganizationID, receivable.ID, receivable.Original-receivable.Outstanding, 0, "REVERSED"); err != nil {
			return err
		}
		newVersion, err := s.o.Store.SetInvoiceStatus(ctx, tx, t.OrganizationID, id, models.InvoiceStatusChange{
			PreviousStatus: state.Status, NewStatus: newStatus, Command: "void",
			ActorType: string(t.ActorType), ActorID: t.ActorID, Reason: in.Reason, ApprovalReference: in.ApprovalRequestID,
		})
		if err != nil {
			return err
		}
		if receivable.Outstanding > 0 {
			if err := s.o.Store.MarkInvoiceVoided(ctx, tx, t.OrganizationID, id, noteID); err != nil {
				return err
			}
			if err := s.record(ctx, tx, t, "credit_note.issued.v1", "credit_note", noteID, 1, map[string]any{"creditNoteId": noteID, "invoiceId": id, "currency": state.Currency, "amountMinor": receivable.Outstanding, "reversal": true}); err != nil {
				return err
			}
		}
		entry := audit.EntryFromTenant(t, "invoice.void_approved", "invoice", id)
		entry.ApprovalReference = in.ApprovalRequestID
		entry.Reason = in.Reason
		if err := s.o.Audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "invoice.voided.v1", "invoice", id, newVersion, map[string]any{"invoiceId": id, "status": newStatus, "previousStatus": state.Status, "currency": state.Currency, "reversalCreditNoteId": noteID, "reversedAmountMinor": receivable.Outstanding})
	})
	if err != nil {
		return nil, err
	}
	return s.GetInvoice(ctx, t, id)
}

// InvoiceStatusHistory returns an invoice's status changes.
func (s *Service) InvoiceStatusHistory(ctx context.Context, t tenant.Context, id string) ([]map[string]any, error) {
	if _, err := s.GetInvoice(ctx, t, id); err != nil {
		return nil, err
	}
	return s.o.Store.ListInvoiceStatusHistory(ctx, t.OrganizationID, id)
}

// CreditInvoice issues a credit note against the unpaid part of an issued
// invoice.
func (s *Service) CreditInvoice(ctx context.Context, t tenant.Context, id string, in models.CreditNoteInput) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return nil, err
	}
	if err := expectedRequired(in.ExpectedVersion); err != nil {
		return nil, err
	}
	if in.AmountMinor <= 0 || strings.TrimSpace(in.Reason) == "" {
		return nil, apperrors.Validation("A positive credit amount and reason are required.", nil)
	}
	in.AffectedLines = models.RawOr(in.AffectedLines, "[]")
	noteID := ids.New("crn")
	err := s.tx(ctx, func(tx pgx.Tx) error {
		state, err := s.o.Store.LockInvoice(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if state.Version != in.ExpectedVersion {
			return apperrors.Conflict("Invoice version changed.", nil)
		}
		if err := s.ensurePostingPeriodOpen(ctx, tx, t.OrganizationID, s.o.Now()); err != nil {
			return err
		}
		if state.Status != "ISSUED" && state.Status != "PARTIALLY_PAID" && state.Status != "PAID" {
			return apperrors.Conflict("Only an issued invoice may be credited.", nil)
		}
		if in.AmountMinor > state.Total {
			return apperrors.Conflict("Credit note exceeds the eligible invoice value.", nil)
		}
		receivable, err := s.o.Store.LockReceivable(ctx, tx, t.OrganizationID, id)
		if err != nil {
			return err
		}
		if in.AmountMinor > receivable.Outstanding {
			return apperrors.Conflict("Credit note exceeds the unpaid receivable value; paid value requires an authoritative refund workflow.", nil)
		}
		if err := s.o.Store.InsertCreditNote(ctx, tx, noteID, t.OrganizationID, id, state.Currency, in.AmountMinor, in.AffectedLines, in.Reason, t.ActorID); err != nil {
			return err
		}
		newOriginal := receivable.Original - in.AmountMinor
		newOutstanding := receivable.Outstanding - in.AmountMinor
		if err := s.o.Store.AdjustReceivable(ctx, tx, t.OrganizationID, receivable.ID, newOriginal, newOutstanding, models.ReceivableStatusAfterCredit(newOutstanding, receivable.Paid)); err != nil {
			return err
		}
		if err := s.o.Store.AppendReceivableLedger(ctx, tx, models.ReceivableLedgerEntry{OrganizationID: t.OrganizationID,
			ReceivableID: receivable.ID, EntryType: "CREDIT_NOTE", AmountMinor: in.AmountMinor, Currency: state.Currency,
			BalanceAfterMinor: newOutstanding, SourceType: "CREDIT_NOTE", SourceID: noteID, CreatedBy: t.ActorID}); err != nil {
			return err
		}
		newStatus := state.Status
		if newOutstanding == 0 {
			newStatus = "CREDITED"
		}
		nv, err := s.o.Store.CreditInvoiceTotals(ctx, tx, t.OrganizationID, id, in.AmountMinor, newStatus)
		if err != nil {
			return err
		}
		// Section 61.8 (X3): a credit note that clears the balance credits the
		// invoice.
		if newStatus == "CREDITED" && state.Status != "CREDITED" {
			if err := s.record(ctx, tx, t, "invoice.credited.v1", "invoice", id, nv, map[string]any{"invoiceId": id, "status": newStatus, "previousStatus": state.Status, "currency": state.Currency, "creditNoteId": noteID}); err != nil {
				return err
			}
		}
		if err := s.record(ctx, tx, t, "receivable.adjusted.v1", "receivable", receivable.ID, nv, map[string]any{"receivableId": receivable.ID, "invoiceId": id, "currency": state.Currency, "creditAmountMinor": in.AmountMinor, "outstandingAmountMinor": newOutstanding}); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "credit_note.issued.v1", "credit_note", noteID, 1, map[string]any{"creditNoteId": noteID, "invoiceId": id, "currency": state.Currency, "amountMinor": in.AmountMinor, "invoiceVersion": nv})
	})
	if err != nil {
		return nil, err
	}
	return s.o.Store.GetCreditNote(ctx, t.OrganizationID, noteID)
}

// ListReceivables lists the organization's receivables.
func (s *Service) ListReceivables(ctx context.Context, t tenant.Context) ([]map[string]any, error) {
	if err := s.gate(s.o.Flags.Receivables, false); err != nil {
		return nil, err
	}
	return s.o.Store.ListReceivables(ctx, t.OrganizationID)
}

// GetReceivable reads one receivable.
func (s *Service) GetReceivable(ctx context.Context, t tenant.Context, id string) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Receivables, false); err != nil {
		return nil, err
	}
	return s.o.Store.GetReceivable(ctx, t.OrganizationID, id)
}

// ApplyPayment applies Wallet's payment event to an invoice's receivable.
// Events at or below the receivable's source version are ignored.
func (s *Service) ApplyPayment(ctx context.Context, in models.PaymentEvent) error {
	if err := s.gate(s.o.Flags.Receivables, true); err != nil {
		return err
	}
	if in.EventID == "" || in.OrganizationID == "" || in.InvoiceID == "" || in.AmountMinor <= 0 || in.SourceVersion <= 0 {
		return apperrors.Validation("Payment event is incomplete.", nil)
	}
	currency, err := models.NormalizeCurrency(in.Currency)
	if err != nil {
		return err
	}
	t := tenant.Context{OrganizationID: in.OrganizationID, ActorType: tenant.ActorTypeSystem, ActorID: "payment-wallet-service"}
	return s.tx(ctx, func(tx pgx.Tx) error {
		receivable, err := s.o.Store.LockReceivable(ctx, tx, in.OrganizationID, in.InvoiceID)
		if err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return apperrors.NotFound("Resource not found.", nil)
			}
			return err
		}
		if receivable.SourceVersion >= in.SourceVersion {
			return nil
		}
		if currency != receivable.Currency {
			return apperrors.Conflict("Payment currency does not match the invoice.", nil)
		}
		amount := in.AmountMinor
		if amount > receivable.Outstanding {
			amount = receivable.Outstanding
		}
		newPaid := receivable.Paid + amount
		newOutstanding := receivable.Original - newPaid
		status := "PARTIALLY_PAID"
		if newOutstanding == 0 {
			status = "PAID"
		}
		if err := s.o.Store.InsertReceivablePayment(ctx, tx, receivable.ID, in, amount, currency); err != nil {
			return err
		}
		if err := s.o.Store.ApplyReceivablePayment(ctx, tx, receivable.ID, in, newPaid, newOutstanding, status); err != nil {
			return err
		}
		if amount > 0 {
			if err := s.o.Store.AppendReceivableLedger(ctx, tx, models.ReceivableLedgerEntry{OrganizationID: in.OrganizationID,
				ReceivableID: receivable.ID, EntryType: "PAYMENT_RECEIVED", AmountMinor: amount, Currency: currency,
				BalanceAfterMinor: newOutstanding, SourceType: "PAYMENT_EVENT", SourceID: in.EventID, CreatedBy: "payment-wallet-service"}); err != nil {
				return err
			}
		}
		previousInvoiceStatus, invoiceVersion, err := s.o.Store.SetInvoicePaymentStatus(ctx, tx, in.OrganizationID, in.InvoiceID, status)
		if err != nil {
			return err
		}
		// Section 61.8 (X3): the invoice's own payment state, once per move.
		if invoiceVersion > 0 && previousInvoiceStatus != status {
			if err := s.record(ctx, tx, t, "invoice."+strings.ToLower(status)+".v1", "invoice", in.InvoiceID, invoiceVersion, map[string]any{"invoiceId": in.InvoiceID, "status": status, "previousStatus": previousInvoiceStatus, "currency": currency, "paidMinor": newPaid, "outstandingMinor": newOutstanding}); err != nil {
				return err
			}
		}
		return s.record(ctx, tx, t, "receivable.payment_applied.v1", "receivable", receivable.ID, in.SourceVersion, map[string]any{"receivableId": receivable.ID, "invoiceId": in.InvoiceID, "currency": currency, "amountMinor": amount, "status": status, "sourceVersion": in.SourceVersion})
	})
}

// SweepOverdue marks receivables past due as OVERDUE and moves their issued
// or part-paid invoices to OVERDUE too, with status history, audit and an
// invoice.overdue event per invoice (Section 58.9).
func (s *Service) SweepOverdue(ctx context.Context, limit int) (int64, error) {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return 0, nil
	}
	if limit <= 0 {
		limit = 100
	}
	var moved int64
	err := s.tx(ctx, func(tx pgx.Tx) error {
		due, err := s.o.Store.SweepOverdue(ctx, tx, limit)
		if err != nil {
			return err
		}
		moved = int64(len(due))
		for _, r := range due {
			t := tenant.Context{OrganizationID: r.OrganizationID, ActorType: tenant.ActorTypeSystem, ActorID: "invoice-overdue-worker"}
			state, err := s.o.Store.LockInvoice(ctx, tx, r.OrganizationID, r.InvoiceID)
			if err != nil {
				return err
			}
			next, err := models.NextInvoiceStatus(state.Status, "overdue")
			if err != nil {
				continue // e.g. already OVERDUE, paid, credited or voided
			}
			version, err := s.o.Store.SetInvoiceStatus(ctx, tx, r.OrganizationID, r.InvoiceID, models.InvoiceStatusChange{
				PreviousStatus: state.Status, NewStatus: next, Command: "overdue", ActorType: string(t.ActorType), ActorID: t.ActorID,
			})
			if err != nil {
				return err
			}
			if err := s.record(ctx, tx, t, "invoice.overdue.v1", "invoice", r.InvoiceID, version, map[string]any{"invoiceId": r.InvoiceID, "status": next, "previousStatus": state.Status, "currency": state.Currency, "totalMinor": state.Total, "dueDate": state.Due.Format("2006-01-02")}); err != nil {
				return err
			}
		}
		return nil
	})
	return moved, err
}

// WriteOffReceivable writes off a receivable's unpaid remainder (spec 57.6:
// the write-off movement of the receivables subledger). The paid part
// stands; the remainder leaves the open balance with a recorded reason.
func (s *Service) WriteOffReceivable(ctx context.Context, t tenant.Context, id, reason string) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Receivables, true); err != nil {
		return nil, err
	}
	reason = strings.TrimSpace(reason)
	if reason == "" {
		return nil, apperrors.Validation("A write-off reason is required.", []apperrors.FieldViolation{{Field: "reason", Message: "Required."}})
	}
	err := s.tx(ctx, func(tx pgx.Tx) error {
		receivable, status, err := s.o.Store.LockReceivableByID(ctx, tx, t.OrganizationID, id)
		if errors.Is(err, pgx.ErrNoRows) {
			return apperrors.NotFound("Resource not found.", nil)
		} else if err != nil {
			return err
		}
		if receivable.Outstanding <= 0 || status == "WRITTEN_OFF" || status == "REVERSED" || status == "DISPUTED" {
			return apperrors.New(http.StatusConflict, "state_transition_invalid", "Only an open receivable with an unpaid balance can be written off.", nil)
		}
		if err := s.ensurePostingPeriodOpen(ctx, tx, t.OrganizationID, s.o.Now()); err != nil {
			return err
		}
		if err := s.o.Store.WriteOffReceivable(ctx, tx, t.OrganizationID, id); err != nil {
			return err
		}
		writeOffID := ids.New("rwo")
		if err := s.o.Store.AppendReceivableLedger(ctx, tx, models.ReceivableLedgerEntry{OrganizationID: t.OrganizationID,
			ReceivableID: id, EntryType: "WRITE_OFF", AmountMinor: receivable.Outstanding, Currency: receivable.Currency,
			BalanceAfterMinor: 0, SourceType: "WRITE_OFF", SourceID: writeOffID, CreatedBy: t.ActorID}); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "receivable.written_off.v1", "receivable", id, receivable.SourceVersion+1, map[string]any{"receivableId": id, "writeOffId": writeOffID, "currency": receivable.Currency, "amountMinor": receivable.Outstanding, "reason": reason})
	})
	if err != nil {
		return nil, err
	}
	return s.o.Store.GetReceivable(ctx, t.OrganizationID, id)
}

// ReceivableLedger lists one receivable's subledger entries.
func (s *Service) ReceivableLedger(ctx context.Context, t tenant.Context, id string) ([]map[string]any, error) {
	if err := s.gate(s.o.Flags.Receivables, false); err != nil {
		return nil, err
	}
	if _, err := s.o.Store.GetReceivable(ctx, t.OrganizationID, id); err != nil {
		return nil, err
	}
	return s.o.Store.ReceivableLedger(ctx, t.OrganizationID, id)
}
