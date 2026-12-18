package adminresources

import (
	"context"
	"errors"
	"io"

	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/mediaclient"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// documentKind is the only kind whose records carry a file HQ may view: a
// rider's, driver's or vehicle's onboarding document.
const documentKind = "provider-case-documents"

// DocumentFiles opens stored onboarding documents (CF Media). Verification is
// listed there as a read-only document reviewer.
type DocumentFiles interface {
	Content(ctx context.Context, id string) (io.ReadCloser, string, error)
}

// WithDocuments lets HQ view a document's file through the owner read
// channel, after the same delegation, scope, grant and audit checks as the
// document record itself. Without it no content is served.
func (s *SourceReader) WithDocuments(db *pgxpool.Pool, files DocumentFiles) *SourceReader {
	s.db, s.files = db, files
	return s
}

func (s *SourceReader) ServesContent(kind string) bool {
	return kind == documentKind && s.db != nil && s.files != nil
}

func (s *SourceReader) Content(ctx context.Context, kind, ref string) (io.ReadCloser, string, error) {
	if !s.ServesContent(kind) {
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
	body, stored, err := s.files.Content(ctx, id)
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
