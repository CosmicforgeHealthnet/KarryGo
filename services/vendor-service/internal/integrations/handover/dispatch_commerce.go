package handover

import (
	"context"
	"net/http"
	"net/url"

	"cosmicforge/logistics/shared/go/dispatchcommerce"
	credential "cosmicforge/logistics/shared/go/handover"
)

// Commerce missions use Dispatch's native stop-scoped pickup authority. The
// legacy secure-handover API is a separate capability and cannot verify them.
func (a *Dispatch) commercePickup(ctx context.Context, b Binding, correlation string) (Observation, error) {
	var mission dispatchcommerce.Mission
	path := dispatchcommerce.APIBase + dispatchcommerce.MissionPath + "/" + url.PathEscape(b.MissionRef)
	if err := a.callPath(ctx, http.MethodGet, path, nil, "", correlation, &mission); err != nil {
		return Observation{}, err
	}
	if mission.MissionRef != b.MissionRef || mission.Version < 1 || b.ManifestRef == "" || b.ManifestVersion < 1 {
		return Observation{}, ErrInvalid
	}
	for _, stop := range mission.Stops {
		if stop.StopRef != b.StopRef {
			continue
		}
		if stop.ManifestRef != b.ManifestRef || stop.ManifestVersion != b.ManifestVersion {
			return Observation{}, ErrInvalid
		}
		status := ""
		switch stop.HandoverStatus {
		case "ISSUED":
			status = "ACTIVE"
		case "VERIFIED", "CONSUMED":
			status = "CONSUMED"
		default:
			return Observation{}, ErrUnavailable
		}
		return validateObservation(Observation{Binding: b, HandoverRef: credential.BuildChallengeID("dispatch", credential.StepPickup, b.MissionRef+":"+b.StopRef), Stage: "PICKUP", Status: status, SourceVersion: mission.Version}, b, "PICKUP")
	}
	return Observation{}, ErrInvalid
}

func (a *Dispatch) readCommercePickup(ctx context.Context, b Binding, correlation string) (Observation, error) {
	return a.commercePickup(ctx, b, correlation)
}

func (a *Dispatch) confirmCommercePickup(ctx context.Context, c Confirmation) (Observation, error) {
	if c.Method != "OTP" || c.OperationRef == "" || c.Credential == "" {
		return Observation{}, ErrInvalid
	}
	current, err := a.commercePickup(ctx, c.Binding, c.CorrelationID)
	if err != nil {
		return Observation{}, err
	}
	if current.HandoverRef != c.HandoverRef {
		return Observation{}, ErrInvalid
	}
	if current.Status == "CONSUMED" {
		return current, nil
	}
	request := dispatchcommerce.PickupVerificationRequest{OperationRef: c.OperationRef, Code: c.Credential, ExpectedVersion: current.SourceVersion}
	path := dispatchcommerce.APIBase + dispatchcommerce.MissionPath + "/" + url.PathEscape(c.MissionRef) + "/stops/" + url.PathEscape(c.StopRef) + "/verify-pickup"
	var ignored dispatchcommerce.Mission
	if err := a.callPath(ctx, http.MethodPost, path, request, c.OperationRef, c.CorrelationID, &ignored); err != nil {
		return Observation{}, err
	}
	observed, err := a.commercePickup(ctx, c.Binding, c.CorrelationID)
	if err != nil || observed.Status != "CONSUMED" {
		return Observation{}, ErrUnknown
	}
	return observed, nil
}
