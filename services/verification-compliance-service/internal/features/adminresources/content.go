package adminresources

import (
	"bytes"
	"context"
	"errors"
	"io"
	"strconv"

	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/mediaclient"
	vi "cosmicforge/logistics/shared/go/verificationintake"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kinds whose records carry files HQ may view: a rider's, driver's or
// vehicle's onboarding document (one file each), and a vendor case (one file
// per document, requested as "<case>:<document>"). Vendor and provider cases
// also serve who they are about as "<case>:applicant".
const (
	documentKind     = "provider-case-documents"
	vendorCaseKind   = "vendor-cases"
	providerCaseKind = "provider-cases"
)

// DocumentFiles opens stored documents. Verification is listed on the media
// platform as a read-only document reviewer.
type DocumentFiles interface {
	Content(ctx context.Context, id string) (io.ReadCloser, string, error)
}

// WithDocuments lets HQ view a record's file through the owner read channel,
// after the same delegation, scope, grant and audit checks as the record
// itself. legacy serves provider documents ("/files/<id>/content"), private
// serves vendor documents ("mobj_..."). Either may be nil.
func (s *SourceReader) WithDocuments(db *pgxpool.Pool, legacy, private DocumentFiles) *SourceReader {
	s.db, s.files, s.privateFiles = db, legacy, private
	return s
}

func (s *SourceReader) ServesContent(kind string) bool {
	if s.db == nil {
		return false
	}
	return kind == documentKind && s.files != nil || kind == vendorCaseKind || kind == providerCaseKind
}

func (s *SourceReader) Content(ctx context.Context, kind, ref, document string) (io.ReadCloser, string, error) {
	if !s.ServesContent(kind) {
		return nil, "", adminowner.ErrNoContent
	}
	if document == vi.ApplicantDocument && (kind == vendorCaseKind || kind == providerCaseKind) {
		return s.applicant(ctx, kind, ref)
	}
	if kind == providerCaseKind {
		return nil, "", adminowner.ErrNoContent
	}
	if kind == vendorCaseKind {
		if s.privateFiles == nil {
			return nil, "", adminowner.ErrNoContent
		}
		return s.vendorDocument(ctx, ref, document)
	}
	if document != "" {
		return nil, "", adminowner.ErrNoContent
	}
	var address, contentType string
	err := s.db.QueryRow(ctx, `SELECT COALESCE(document_url,''), COALESCE(content_type,'') FROM provider_verification_case_documents WHERE id=$1::uuid`, ref).Scan(&address, &contentType)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", adminowner.ErrNoContent
	}
	if err != nil {
		return nil, "", err
	}
	id, ok := mediaclient.AssetID(address)
	if !ok {
		return nil, "", adminowner.ErrNoContent
	}
	return open(ctx, s.files, id, contentType)
}

// vendorDocument serves one document of a vendor case: it must be listed on
// the case and have a recorded file.
func (s *SourceReader) vendorDocument(ctx context.Context, ref, document string) (io.ReadCloser, string, error) {
	if document == "" {
		return nil, "", adminowner.ErrNoContent
	}
	// A document is named by its ref (vdoc_...) or by its position on the
	// case (1, 2, ...), which is all HQ's case list carries.
	if n, err := strconv.Atoi(document); err == nil && n >= 1 && n <= 64 && strconv.Itoa(n) == document {
		if err := s.db.QueryRow(ctx, `SELECT COALESCE(document_refs->>($2-1),'') FROM vendor_verification_cases WHERE id=$1::uuid`, ref, n).Scan(&document); errors.Is(err, pgx.ErrNoRows) || err == nil && document == "" {
			return nil, "", adminowner.ErrNoContent
		} else if err != nil {
			return nil, "", err
		}
	}
	var file string
	err := s.db.QueryRow(ctx, `SELECT COALESCE(document_files->>$2,'') FROM vendor_verification_cases WHERE id=$1::uuid AND document_refs ? $2`, ref, document).Scan(&file)
	if errors.Is(err, pgx.ErrNoRows) || err == nil && file == "" {
		return nil, "", adminowner.ErrNoContent
	}
	if err != nil {
		return nil, "", err
	}
	return open(ctx, s.privateFiles, file, "")
}

// applicant serves who a case is about, as submitted. A case submitted before
// details were captured has none.
func (s *SourceReader) applicant(ctx context.Context, kind, ref string) (io.ReadCloser, string, error) {
	table := map[string]string{vendorCaseKind: "vendor_verification_cases", providerCaseKind: "provider_verification_cases"}[kind]
	var raw []byte
	err := s.db.QueryRow(ctx, `SELECT applicant FROM `+table+` WHERE id=$1::uuid AND jsonb_array_length(applicant) > 0`, ref).Scan(&raw)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", adminowner.ErrNoContent
	}
	if err != nil {
		return nil, "", err
	}
	return io.NopCloser(bytes.NewReader(raw)), vi.ApplicantMediaType, nil
}

func open(ctx context.Context, files DocumentFiles, id, contentType string) (io.ReadCloser, string, error) {
	body, stored, err := files.Content(ctx, id)
	if errors.Is(err, mediaclient.ErrNotFound) {
		return nil, "", adminowner.ErrNoContent
	}
	if err != nil {
		return nil, "", err
	}
	if stored != "" {
		contentType = stored
	}
	return body, contentType, nil
}

var _ adminowner.ContentSource = (*SourceReader)(nil)
