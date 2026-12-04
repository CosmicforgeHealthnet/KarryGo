package usecases

import (
	"context"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/compliance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// RestrictTx applies a restriction inside the caller's transaction (Section
// 66 COMP-002: a consumed verification revocation restricts its provider or
// asset in the same transaction that records the event). The restriction is
// enforced locally at once; propagation to the execution services is durable
// (restriction operations plus outbox) and reconciled by the restriction
// worker, so a revocation never waits on a remote call.
func (s *Service) RestrictTx(ctx context.Context, tx pgx.Tx, t tenant.Context, in models.RestrictInput) (models.Restriction, error) {
	if strings.TrimSpace(in.SubjectType) == "" || strings.TrimSpace(in.SubjectReference) == "" ||
		strings.TrimSpace(in.ReasonCode) == "" || strings.TrimSpace(in.SourceReference) == "" {
		return models.Restriction{}, apperrors.BadRequest("Subject, reason and source are required.", nil)
	}
	return s.createRestrictionTx(ctx, tx, t, in)
}
