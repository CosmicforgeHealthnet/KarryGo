package bridge

import (
	"errors"
	"io"
	"mime"
	"net/http"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/clients"
	"cosmicforge/logistics/services/admin-backoffice-service/internal/persistence"
	"cosmicforge/logistics/shared/go/adminread"
)

// viewableTypes are the file types HQ may open inline, plus a case's
// applicant details (who it is about). Anything else is refused rather than
// handed to a browser.
var viewableTypes = map[string]bool{
	"image/jpeg": true, "image/png": true, "image/webp": true, "image/heic": true, "application/pdf": true,
	// verificationintake.ApplicantMediaType (not imported: the intake
	// package brings dependencies this service does not carry).
	"application/vnd.cosmicforge.applicant+json": true,
}

// serveResourceContent passes one record's file (a verification document)
// through to HQ after the same delegation, policy, scope and rate checks as
// the record read. The owner repeats them; nothing is stored here.
func (b *Bridge) serveResourceContent(w http.ResponseWriter, r *http.Request, a persistence.Audit, correlation, owner, kind, ref string, q adminread.Query, fail func(int, string)) {
	body, contentType, err := b.resources[owner].Content(r.Context(), q, kind, ref)
	switch {
	case errors.Is(err, clients.ErrScopeDenied):
		fail(403, "forbidden")
		return
	case errors.Is(err, clients.ErrNotFound):
		fail(404, "not_found")
		return
	case errors.Is(err, clients.ErrInvalid):
		fail(503, "owner_contract_invalid")
		return
	case err != nil:
		fail(503, "owner_unavailable")
		return
	}
	defer body.Close()
	media, _, perr := mime.ParseMediaType(contentType)
	if perr != nil || !viewableTypes[media] {
		fail(415, "unsupported_media")
		return
	}
	a.Outcome = "AUTHORIZED"
	if !b.audit(r, a) {
		b.reply(w, correlation, 503, nil, &apiError{Code: "audit_unavailable", Message: "Request could not be completed.", Retryable: true})
		return
	}
	w.Header().Set("Content-Type", media)
	w.Header().Set("Content-Disposition", "inline")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("X-Correlation-ID", correlation)
	w.WriteHeader(http.StatusOK)
	_, _ = io.Copy(w, io.LimitReader(body, clients.MaxContentBytes))
}
