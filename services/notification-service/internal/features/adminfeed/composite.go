package adminfeed

import (
	"context"

	"cosmicforge/logistics/services/notification-service/internal/features/adminresources"
	"cosmicforge/logistics/shared/go/admincampaign"
	"cosmicforge/logistics/shared/go/admincontext"
	"cosmicforge/logistics/shared/go/adminowner"
	"github.com/jackc/pgx/v5"
)

// Definitions is every kind the owner boundary serves: campaign revisions
// (owner context publication for HQ campaign readback) plus the Notification
// owner profile.
func Definitions() map[string]adminowner.Definition {
	out := map[string]adminowner.Definition{"campaign-revisions": {Kind: "campaign-revisions", Capability: "hq.campaigns.readback", SourceContract: admincampaign.Contract}}
	for kind, definition := range adminowner.NotificationProfile().Definitions {
		out[kind] = definition
	}
	return out
}

// CompositeSource sends campaign revisions to the campaign binding adapter and
// every profile kind to the compiled SQL dictionary.
type CompositeSource struct {
	Campaigns SourceReader
	Resources *adminowner.SQLSource
}

func Composite() CompositeSource {
	return CompositeSource{Resources: adminresources.Source()}
}

func (c CompositeSource) Binding(ctx context.Context, tx pgx.Tx, kind, ref string) (admincontext.RecordBinding, error) {
	if kind == "campaign-revisions" {
		return c.Campaigns.Binding(ctx, tx, kind, ref)
	}
	return c.Resources.Binding(ctx, tx, kind, ref)
}

func (c CompositeSource) Read(ctx context.Context, tx pgx.Tx, kind, ref string, detail bool) (adminowner.Resource, error) {
	if kind == "campaign-revisions" {
		return c.Campaigns.Read(ctx, tx, kind, ref, detail)
	}
	return c.Resources.Read(ctx, tx, kind, ref, detail)
}

var _ adminowner.Source = CompositeSource{}
