package threadrepositories

import (
	"context"
	"fmt"
	"time"

	"cosmicforge/logistics/services/communication-service/internal/database"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
)

// SupportMember is a support agent currently joined to a chat.
type SupportMember struct {
	AgentID     string
	DisplayName string
	CaseRef     string
	JoinedAt    time.Time
	ExpiresAt   time.Time
}

// JoinSupport records (or renews) an agent's join and makes the thread sync,
// so CF Meet adds them. Called inside the transaction that locked the thread.
func (s *Store) JoinSupport(ctx context.Context, q database.Querier, threadID string, m SupportMember) error {
	if _, err := q.Exec(ctx, `
		INSERT INTO comm_support_members (thread_id, agent_id, display_name, case_ref, joined_at, expires_at)
		VALUES ($1, $2, $3, $4, $5, $6)
		ON CONFLICT (thread_id, agent_id) DO UPDATE SET
			display_name = EXCLUDED.display_name, case_ref = EXCLUDED.case_ref,
			joined_at = CASE WHEN comm_support_members.left_at IS NULL AND comm_support_members.expires_at > EXCLUDED.joined_at
				THEN comm_support_members.joined_at ELSE EXCLUDED.joined_at END,
			expires_at = EXCLUDED.expires_at, left_at = NULL`,
		threadID, m.AgentID, m.DisplayName, m.CaseRef, m.JoinedAt, m.ExpiresAt); err != nil {
		return fmt.Errorf("join support: %w", err)
	}
	return s.resync(ctx, q, threadID)
}

// LeaveSupport ends an agent's join, reporting whether they were joined.
func (s *Store) LeaveSupport(ctx context.Context, q database.Querier, threadID, agentID string, now time.Time) (bool, error) {
	tag, err := q.Exec(ctx, `UPDATE comm_support_members SET left_at = $3
		WHERE thread_id = $1 AND agent_id = $2 AND left_at IS NULL AND expires_at > $3`, threadID, agentID, now)
	if err != nil {
		return false, fmt.Errorf("leave support: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return false, nil
	}
	return true, s.resync(ctx, q, threadID)
}

// ActiveSupport lists the agents joined to a thread right now.
func (s *Store) ActiveSupport(ctx context.Context, q database.Querier, threadID string, now time.Time) ([]SupportMember, error) {
	rows, err := q.Query(ctx, `SELECT agent_id, display_name, case_ref, joined_at, expires_at FROM comm_support_members
		WHERE thread_id = $1 AND left_at IS NULL AND expires_at > $2 ORDER BY joined_at, agent_id`, threadID, now)
	if err != nil {
		return nil, fmt.Errorf("list support: %w", err)
	}
	defer rows.Close()
	var out []SupportMember
	for rows.Next() {
		var m SupportMember
		if err := rows.Scan(&m.AgentID, &m.DisplayName, &m.CaseRef, &m.JoinedAt, &m.ExpiresAt); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// ExpireSupport closes joins that ran out, and on open chats makes the thread
// sync so CF Meet removes the agent. Returns how many joins ended.
func (s *Store) ExpireSupport(ctx context.Context, q database.Querier, now time.Time, limit int) (int64, error) {
	rows, err := q.Query(ctx, `
		UPDATE comm_support_members SET left_at = expires_at
		WHERE (thread_id, agent_id) IN (
			SELECT thread_id, agent_id FROM comm_support_members
			WHERE left_at IS NULL AND expires_at <= $1 ORDER BY expires_at LIMIT $2 FOR UPDATE SKIP LOCKED)
		RETURNING thread_id::text`, now, limit)
	if err != nil {
		return 0, fmt.Errorf("expire support: %w", err)
	}
	seen := map[string]bool{}
	var n int64
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, err
		}
		seen[id] = true
		n++
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return 0, err
	}
	for id := range seen {
		if err := s.resync(ctx, q, id); err != nil {
			return 0, err
		}
	}
	return n, nil
}

// ThreadsByReference lists every thread about one order, delivery, booking
// or trip, newest first, purged ones included as tombstones. Ride and haul
// chats are one per driver ("<booking>:<driver>"), so the booking id finds
// each driver's chat.
func (s *Store) ThreadsByReference(ctx context.Context, q database.Querier, sourceRef string, limit int) ([]threadmodels.Thread, error) {
	rows, err := q.Query(ctx, `SELECT `+threadColumns+` FROM comm_threads
		WHERE source_ref = $1 OR source_ref = 'dsp-' || $1 OR starts_with(source_ref, $1 || ':') OR starts_with(source_ref, 'dsp-' || $1 || ':')
		ORDER BY created_at DESC LIMIT $2`, sourceRef, limit)
	if err != nil {
		return nil, fmt.Errorf("threads by reference: %w", err)
	}
	defer rows.Close()
	var out []threadmodels.Thread
	for rows.Next() {
		t, err := scanThread(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// SetLegalHold puts a thread on or off legal hold, reporting whether the
// thread exists and still has its content (a purged thread cannot be held).
func (s *Store) SetLegalHold(ctx context.Context, q database.Querier, threadID string, hold bool) (bool, error) {
	tag, err := q.Exec(ctx, `UPDATE comm_threads SET legal_hold = $2, updated_at = now() WHERE id = $1 AND state <> 'PURGED'`, threadID, hold)
	if err != nil {
		return false, fmt.Errorf("set legal hold: %w", err)
	}
	return tag.RowsAffected() == 1, nil
}

// SupportUser is a support agent's CF Meet user in a thread.
type SupportUser struct {
	UserID      string
	DisplayName string
}

// SupportUsers lists every agent who ever joined a thread, so apps can label
// their messages after they left too.
func (s *Store) SupportUsers(ctx context.Context, q database.Querier, threadID string) ([]SupportUser, error) {
	rows, err := q.Query(ctx, `SELECT i.cfmeet_user_id::text, m.display_name FROM comm_support_members m
		JOIN comm_identities i ON i.actor_type = 'support_agent' AND i.actor_id = m.agent_id
		WHERE m.thread_id = $1 AND i.cfmeet_user_id IS NOT NULL ORDER BY m.joined_at`, threadID)
	if err != nil {
		return nil, fmt.Errorf("support users: %w", err)
	}
	defer rows.Close()
	var out []SupportUser
	for rows.Next() {
		var u SupportUser
		if err := rows.Scan(&u.UserID, &u.DisplayName); err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return out, rows.Err()
}

// resync makes the sync worker bring CF Meet's members in line.
func (s *Store) resync(ctx context.Context, q database.Querier, threadID string) error {
	_, err := q.Exec(ctx, `UPDATE comm_threads SET desired_generation = desired_generation + 1, next_sync_at = now(), sync_attempts = 0, updated_at = now()
		WHERE id = $1 AND state <> 'PURGED'`, threadID)
	if err != nil {
		return fmt.Errorf("mark thread for sync: %w", err)
	}
	return nil
}
