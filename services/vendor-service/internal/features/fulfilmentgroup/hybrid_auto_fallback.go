package fulfilmentgroup

import (
	"context"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// AutoFallbackAfter is how long a packed, ready order may wait for one of the
// shop's own riders to accept it before a Karryam rider takes it. It applies
// only to branches whose delivery is "my riders, Karryam as backup" and whose
// backup cases include "none of my riders are free".
const AutoFallbackAfter = 10 * time.Minute

const autoFallbackPrefix = "auto-fallback:"

// autoFallbackRef names the automatic handover for one mission version. The
// version is part of the name so a retry rebuilds exactly the same request.
func autoFallbackRef(missionID string, version int64) string {
	return fmt.Sprintf("%s%s:%d", autoFallbackPrefix, missionID, version)
}

func parseAutoFallbackRef(ref string) (string, int64, bool) {
	rest, ok := strings.CutPrefix(ref, autoFallbackPrefix)
	if !ok {
		return "", 0, false
	}
	cut := strings.LastIndex(rest, ":")
	if cut <= 0 {
		return "", 0, false
	}
	version, err := strconv.ParseInt(rest[cut+1:], 10, 64)
	if err != nil || version < 1 {
		return "", 0, false
	}
	return rest[:cut], version, true
}

// AutoFallbackCandidate is a vendor mission due for, or part-way through, an
// automatic handover to a Karryam rider.
type AutoFallbackCandidate struct {
	MissionID, BusinessID string
	Version               int64
	OperationRef          string // set when an earlier attempt already started
}

// RunAutoHybridFallbacks hands waiting orders to Karryam riders and finishes
// any automatic handover an earlier pass left part-way. It returns how many
// handovers completed in this pass.
func (s *Service) RunAutoHybridFallbacks(ctx context.Context) (int, error) {
	if err := s.guard(); err != nil {
		return 0, err
	}
	if s.fallback == nil {
		return 0, nil
	}
	now := s.now().UTC()
	candidates, err := s.store.AutoFallbackCandidates(ctx, now.Add(-AutoFallbackAfter), 25)
	if err != nil {
		return 0, err
	}
	done := 0
	var firstErr error
	for _, c := range candidates {
		ref := c.OperationRef
		version := c.Version
		if ref != "" {
			missionID, v, ok := parseAutoFallbackRef(ref)
			if !ok || missionID != c.MissionID {
				continue
			}
			version = v
		} else {
			ref = autoFallbackRef(c.MissionID, c.Version)
		}
		fallback, runErr := s.runHybridFallback(ctx, c.BusinessID, "", c.MissionID, HybridFallbackRequest{
			OperationRef: ref, ExpectedVersion: version, ReasonCode: ReasonOwnRiderFirst,
		})
		if runErr != nil {
			if firstErr == nil {
				firstErr = fmt.Errorf("mission %s: %w", c.MissionID, runErr)
			}
			continue
		}
		if fallback.State == FallbackCompleted {
			done++
		}
	}
	return done, firstErr
}
