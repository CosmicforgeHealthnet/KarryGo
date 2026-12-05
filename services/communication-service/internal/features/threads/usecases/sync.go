package threadusecases

import (
	"context"
	"errors"
	"fmt"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/cfmeet"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	"cosmicforge/logistics/shared/go/commcontract"
)

// The system account owns every conversation. Owning them centrally means a
// participant can always be removed (a replaced rider, or everyone once the
// viewing window ends) and no participant has owner rights over another. It
// never receives a session.
const (
	systemActorType   = "system"
	systemActorID     = "karryam"
	systemDisplayName = "Karryam"
)

// nonRetryableWait spaces out attempts that CF Meet refused outright, so an
// operator can see and fix them without the worker hammering CF Meet.
const nonRetryableWait = time.Hour

// SyncPass syncs up to limit due threads and returns how many it synced.
func (s *Service) SyncPass(ctx context.Context, limit int) (int, error) {
	due, err := s.store.ClaimDue(ctx, s.db, limit, 2*time.Minute)
	if err != nil {
		return 0, err
	}
	synced := 0
	for _, d := range due {
		if ctx.Err() != nil {
			return synced, ctx.Err()
		}
		if err := s.syncThread(ctx, d.ThreadID); err != nil {
			wait := threadmodels.SyncBackoff(d.Attempts)
			if !cfmeet.Retryable(err) {
				wait = nonRetryableWait
			}
			_ = s.store.MarkSyncFailed(ctx, s.db, d.ThreadID, wait, errorCode(err))
			continue
		}
		if err := s.store.MarkSynced(ctx, s.db, d.ThreadID, d.Generation); err != nil {
			return synced, err
		}
		synced++
	}
	return synced, nil
}

// syncThread makes CF Meet match one thread's desired state. Every step is
// idempotent, so a crash at any point is repaired by the next attempt.
func (s *Service) syncThread(ctx context.Context, threadID string) error {
	t, err := s.store.Thread(ctx, s.db, threadID)
	if err != nil {
		return err
	}
	if t.State == threadmodels.StatePurged {
		return nil
	}
	members, err := s.store.Members(ctx, s.db, threadID)
	if err != nil {
		return err
	}
	viewExpired, err := s.store.ViewExpired(ctx, s.db, threadID)
	if err != nil {
		return err
	}

	if t.ConversationID == "" {
		if t.State != threadmodels.StateOpen {
			// Closed before CF Meet ever had it (including a close that came
			// before its opening): there is nothing to make in CF Meet.
			return nil
		}
		owner, err := s.systemUser(ctx)
		if err != nil {
			return err
		}
		conv, err := s.cf.CreateConversation(ctx, owner, t.ContextRef(), t.Title, s.retention.Keep)
		if err != nil {
			return err
		}
		if err := s.store.SetConversation(ctx, s.db, t.ID, conv.ID); err != nil {
			return err
		}
		t.ConversationID = conv.ID
	}

	// Calls first: a closed thread or a removed participant must lose the
	// call before anything else.
	if err := s.stopCalls(ctx, t, members); err != nil {
		return err
	}

	conv, err := s.cf.GetConversation(ctx, t.ConversationID)
	if err != nil {
		return err
	}
	if conv.MembersTruncated {
		return errors.New("conversation member list is truncated")
	}
	current := map[string]bool{}
	for _, m := range conv.Members {
		// The conversation summary lists only current members and carries no
		// state; a state, when present, must still be a live one.
		if m.State == "" || m.State == "ACTIVE" || m.State == "INVITED" {
			current[m.PrincipalID] = true
		}
	}
	system, err := s.systemUser(ctx)
	if err != nil {
		return err
	}
	desired := map[string]bool{system: true}
	if !viewExpired {
		for _, m := range members {
			if m.State != threadmodels.MemberActive {
				continue
			}
			id, err := s.memberUser(ctx, m)
			if err != nil {
				return err
			}
			desired[id] = true
		}
	}
	// Support joined to an open chat, until they leave or their time ends.
	if s.support != nil && t.State == threadmodels.StateOpen {
		agents, err := s.support.ActiveSupport(ctx, s.db, t.ID, s.now())
		if err != nil {
			return err
		}
		for _, a := range agents {
			id, err := s.ensureUser(ctx, commcontract.ActorSupport, a.AgentID)
			if err != nil {
				return err
			}
			desired[id] = true
		}
	}
	// Removals before additions, so a slot never briefly has two holders.
	for id := range current {
		if !desired[id] {
			if err := s.cf.RemoveMember(ctx, t.ConversationID, id); err != nil {
				return err
			}
		}
	}
	if conv.LifecycleState == "ACTIVE" {
		for id := range desired {
			if !current[id] {
				if err := s.cf.AddMember(ctx, t.ConversationID, id); err != nil {
					return err
				}
			}
		}
	}

	if t.State == threadmodels.StateClosed && conv.LifecycleState == "ACTIVE" {
		// Re-read: membership changes above moved the version.
		fresh, err := s.cf.GetConversation(ctx, t.ConversationID)
		if err != nil {
			return err
		}
		if _, err := s.cf.SetLifecycle(ctx, t.ConversationID, fresh.Version, "CLOSED", "ORDER_"+t.CloseReason); err != nil {
			return err
		}
	}
	return nil
}

// stopCalls ends every recorded call of a closed thread, and on an open one
// every call involving someone who is no longer an active member.
func (s *Service) stopCalls(ctx context.Context, t threadmodels.Thread, members []threadmodels.Member) error {
	calls, err := s.store.ActiveCalls(ctx, s.db, t.ID)
	if err != nil {
		return err
	}
	for _, c := range calls {
		keep := t.State == threadmodels.StateOpen
		if keep {
			_, callerIn := threadmodels.IsActiveMember(members, c.CallerType, c.CallerID)
			_, calleeIn := threadmodels.IsActiveMember(members, c.CalleeType, c.CalleeID)
			keep = callerIn && calleeIn
		}
		call, err := s.cf.GetCall(ctx, c.ID)
		if cfmeet.IsNotFound(err) {
			if err := s.store.MarkCallEnded(ctx, s.db, c.ID); err != nil {
				return err
			}
			continue
		}
		if err != nil {
			return err
		}
		if call.Terminal() {
			if err := s.store.MarkCallEnded(ctx, s.db, c.ID); err != nil {
				return err
			}
			continue
		}
		if keep {
			continue
		}
		if err := s.cf.StopCall(ctx, call); err != nil {
			return err
		}
		if err := s.store.MarkCallEnded(ctx, s.db, c.ID); err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) memberUser(ctx context.Context, m threadmodels.Member) (string, error) {
	return s.ensureUser(ctx, m.ActorType, m.ActorID)
}

func (s *Service) systemUser(ctx context.Context) (string, error) {
	if err := s.store.EnsureIdentity(ctx, s.db, systemActorType, systemActorID, systemDisplayName); err != nil {
		return "", err
	}
	return s.ensureUser(ctx, systemActorType, systemActorID)
}

// RetentionPass marks closed threads whose viewing window ended, so the next
// sync removes their participants. Content stays in CF Meet until purge.
func (s *Service) RetentionPass(ctx context.Context, limit int) (int64, error) {
	return s.store.ExpireViews(ctx, s.db, s.now(), limit)
}

// PurgePass deletes the CF Meet content of closed threads past their keep
// period. A thread under legal hold is never selected; CF Meet's own legal
// hold refuses the delete as well.
func (s *Service) PurgePass(ctx context.Context, limit int) (int, error) {
	due, err := s.store.DuePurges(ctx, s.db, s.now(), limit)
	if err != nil {
		return 0, err
	}
	purged := 0
	for _, t := range due {
		if t.ConversationID != "" {
			conv, err := s.cf.GetConversation(ctx, t.ConversationID)
			switch {
			case cfmeet.IsNotFound(err):
			case err != nil:
				return purged, fmt.Errorf("purge %s: %s", t.ID, errorCode(err))
			case conv.LifecycleState != "DELETED":
				if _, err := s.cf.SetLifecycle(ctx, t.ConversationID, conv.Version, "DELETED", "RETENTION_EXPIRED"); err != nil {
					return purged, fmt.Errorf("purge %s: %s", t.ID, errorCode(err))
				}
			}
		}
		if err := s.store.MarkPurged(ctx, s.db, t.ID); err != nil {
			return purged, err
		}
		purged++
	}
	return purged, nil
}
