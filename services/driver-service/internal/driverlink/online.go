package driverlink

import (
	"context"
	"errors"
	"fmt"

	"cosmicforge/logistics/shared/go/apperrors"
)

// CodeOnlineElsewhere is the error code a mode returns when the driver is
// online, or on a job, in another mode.
const CodeOnlineElsewhere apperrors.Code = "online_in_other_mode"

func noRelease() {}

// GoOnline is called by a mode before it puts one of its accounts online.
//
// When the account is linked to a driver, it refuses while the same driver is
// online or has unfinished work in any other mode, so two modes can never
// match one driver at once. The answer comes from each mode's own live state,
// so a mode whose online status lapsed on its own never leaves a stale lock.
//
// It holds a per-driver lock until release is called: call release once the
// mode's own online write is done, so two modes cannot both pass the check at
// the same moment. Unlinked accounts, and a mode run on its own (nil
// registry), always pass.
func (r *Registry) GoOnline(ctx context.Context, line Line, providerID string) (release func(), err error) {
	identity := r.identityOrNil()
	if identity == nil {
		return noRelease, nil
	}
	driverID, linked, err := identity.DriverFor(ctx, line, providerID)
	if err != nil {
		return noRelease, apperrors.Unavailable("Your driver account could not be checked. Please try again.", err)
	}
	if !linked {
		return noRelease, nil
	}
	release, err = identity.LockDriver(ctx, driverID)
	if err != nil {
		return noRelease, apperrors.Unavailable("Your driver account could not be checked. Please try again.", err)
	}
	if err := r.checkOtherModes(ctx, identity, driverID, line); err != nil {
		release()
		return noRelease, err
	}
	return release, nil
}

// StillAllowed answers the same question as GoOnline without taking the lock:
// for a mode that brings an account back online on its own (a heartbeat after
// its status lapsed), so it does not revive an account while the driver has
// since gone online elsewhere.
func (r *Registry) StillAllowed(ctx context.Context, line Line, providerID string) error {
	identity := r.identityOrNil()
	if identity == nil {
		return nil
	}
	driverID, linked, err := identity.DriverFor(ctx, line, providerID)
	if err != nil || !linked {
		// Fail open: this path only keeps an already-online driver online.
		return nil
	}
	err = r.checkOtherModes(ctx, identity, driverID, line)
	var appErr *apperrors.Error
	if errors.As(err, &appErr) && appErr.Code == CodeOnlineElsewhere {
		return err
	}
	// Any other failure (a mode's status could not be read) fails open too.
	return nil
}

// Gate is GoOnline and StillAllowed for one mode, in the shape the modes'
// availability services take. A zero Registry always allows.
type Gate struct {
	Registry *Registry
	Line     Line
}

// GoOnline is Registry.GoOnline for the gate's mode.
func (g Gate) GoOnline(ctx context.Context, providerID string) (func(), error) {
	return g.Registry.GoOnline(ctx, g.Line, providerID)
}

// StillAllowed is Registry.StillAllowed for the gate's mode.
func (g Gate) StillAllowed(ctx context.Context, providerID string) error {
	return g.Registry.StillAllowed(ctx, g.Line, providerID)
}

func (r *Registry) checkOtherModes(ctx context.Context, identity Identity, driverID string, line Line) error {
	accounts, err := identity.LinkedAccounts(ctx, driverID)
	if err != nil {
		return apperrors.Unavailable("Your driver account could not be checked. Please try again.", err)
	}
	for _, other := range sortedLines(accounts) {
		if other == line {
			continue
		}
		mode, ok := r.Mode(other)
		if !ok {
			continue
		}
		presence, err := mode.Presence(ctx, accounts[other])
		if err != nil {
			return apperrors.Unavailable(fmt.Sprintf("Your %s status could not be checked. Please try again.", other.Label()), err)
		}
		if !presence.Busy() {
			continue
		}
		message := fmt.Sprintf("You're online in %s. Go offline there before going online here.", other.Label())
		if presence.ActiveJob {
			message = fmt.Sprintf("You have a %s job in progress. Finish it before going online here.", other.Label())
		}
		e := apperrors.Conflict(message, nil)
		e.Code = CodeOnlineElsewhere
		e.Details = map[string]any{"service_line": string(other), "active_job": presence.ActiveJob}
		return e
	}
	return nil
}
