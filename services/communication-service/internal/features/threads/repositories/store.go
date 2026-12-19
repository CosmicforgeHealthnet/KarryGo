// Package threadrepositories persists threads, members, identities, calls and
// the access log. Methods take a database.Querier so they compose into the
// caller's transaction.
package threadrepositories

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/communication-service/internal/database"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
)

// ErrNotFound is returned when a thread or identity does not exist.
var ErrNotFound = errors.New("not found")

// Store is the Postgres store.
type Store struct{}

// NewStore returns the store.
func NewStore() *Store { return &Store{} }

const threadColumns = `id, producer, kind, source_ref, title, state, COALESCE(close_reason, ''), closed_at, view_until, purge_after,
	legal_hold, last_source_version, COALESCE(cfmeet_conversation_id::text, '')`

func scanThread(row pgx.Row) (threadmodels.Thread, error) {
	var t threadmodels.Thread
	err := row.Scan(&t.ID, &t.Producer, &t.Kind, &t.SourceRef, &t.Title, &t.State, &t.CloseReason, &t.ClosedAt, &t.ViewUntil, &t.PurgeAfter,
		&t.LegalHold, &t.LastSourceVersion, &t.ConversationID)
	if errors.Is(err, pgx.ErrNoRows) {
		return t, ErrNotFound
	}
	return t, err
}

// LockThreadByKey serializes every change to one thread for the rest of the
// transaction, including its first creation (the advisory lock covers a row
// that does not exist yet), and returns it with its members. A missing thread
// returns (nil, nil, nil).
func (s *Store) LockThreadByKey(ctx context.Context, q database.Querier, producer, kind, sourceRef string) (*threadmodels.Thread, []threadmodels.Member, error) {
	if _, err := q.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, producer+"\x1f"+kind+"\x1f"+sourceRef); err != nil {
		return nil, nil, fmt.Errorf("lock thread: %w", err)
	}
	t, err := scanThread(q.QueryRow(ctx, `SELECT `+threadColumns+` FROM comm_threads WHERE producer = $1 AND kind = $2 AND source_ref = $3 FOR UPDATE`, producer, kind, sourceRef))
	if errors.Is(err, ErrNotFound) {
		return nil, nil, nil
	}
	if err != nil {
		return nil, nil, fmt.Errorf("load thread: %w", err)
	}
	members, err := s.Members(ctx, q, t.ID)
	if err != nil {
		return nil, nil, err
	}
	return &t, members, nil
}

// Thread loads a thread by id.
func (s *Store) Thread(ctx context.Context, q database.Querier, id string) (threadmodels.Thread, error) {
	return scanThread(q.QueryRow(ctx, `SELECT `+threadColumns+` FROM comm_threads WHERE id = $1`, id))
}

// Members lists every member, active or removed, of a thread.
func (s *Store) Members(ctx context.Context, q database.Querier, threadID string) ([]threadmodels.Member, error) {
	rows, err := q.Query(ctx, `SELECT slot, actor_type, actor_id, display_name, state FROM comm_thread_members WHERE thread_id = $1 ORDER BY added_at, actor_type, actor_id`, threadID)
	if err != nil {
		return nil, fmt.Errorf("load members: %w", err)
	}
	defer rows.Close()
	var out []threadmodels.Member
	for rows.Next() {
		var m threadmodels.Member
		if err := rows.Scan(&m.Slot, &m.ActorType, &m.ActorID, &m.DisplayName, &m.State); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// Save writes a change and marks the thread for sync. It returns the thread
// id (new for a created thread).
//
// ownsName reports whether the producer is the service that signs in an
// account type. Only that service may change the account's name: a vendor
// event names its customer "Customer", and must not overwrite the real name
// customer-service gave.
func (s *Store) Save(ctx context.Context, q database.Querier, c threadmodels.Change, ownsName func(actorType string) bool) (string, error) {
	t := c.Thread
	if c.Create {
		if err := q.QueryRow(ctx, `
			INSERT INTO comm_threads (producer, kind, source_ref, title, state, close_reason, closed_at, view_until, purge_after, last_source_version)
			VALUES ($1, $2, $3, $4, $5, NULLIF($6, ''), $7, $8, $9, $10) RETURNING id`,
			t.Producer, t.Kind, t.SourceRef, t.Title, t.State, t.CloseReason, t.ClosedAt, t.ViewUntil, t.PurgeAfter, t.LastSourceVersion,
		).Scan(&t.ID); err != nil {
			return "", fmt.Errorf("insert thread: %w", err)
		}
	} else {
		if _, err := q.Exec(ctx, `
			UPDATE comm_threads SET title = $2, state = $3, close_reason = NULLIF($4, ''), closed_at = $5, view_until = $6, purge_after = $7,
				last_source_version = $8, desired_generation = desired_generation + 1, next_sync_at = now(), sync_attempts = 0, updated_at = now()
			WHERE id = $1`, t.ID, t.Title, t.State, t.CloseReason, t.ClosedAt, t.ViewUntil, t.PurgeAfter, t.LastSourceVersion); err != nil {
			return "", fmt.Errorf("update thread: %w", err)
		}
	}
	for _, m := range c.Members {
		write := s.insertIdentity
		if ownsName(m.ActorType) {
			write = s.upsertIdentity
		}
		if err := write(ctx, q, m.ActorType, m.ActorID, m.DisplayName); err != nil {
			return "", err
		}
		if _, err := q.Exec(ctx, `
			INSERT INTO comm_thread_members (thread_id, slot, actor_type, actor_id, display_name, state, removed_at)
			VALUES ($1, $2, $3, $4, $5, $6, CASE WHEN $6 = 'REMOVED' THEN now() END)
			ON CONFLICT (thread_id, actor_type, actor_id) DO UPDATE SET
				slot = EXCLUDED.slot, display_name = EXCLUDED.display_name, state = EXCLUDED.state,
				removed_at = CASE WHEN EXCLUDED.state = 'REMOVED' THEN COALESCE(comm_thread_members.removed_at, now()) END,
				added_at = CASE WHEN comm_thread_members.state = 'REMOVED' AND EXCLUDED.state = 'ACTIVE' THEN now() ELSE comm_thread_members.added_at END`,
			t.ID, m.Slot, m.ActorType, m.ActorID, m.DisplayName, m.State); err != nil {
			// The partial unique index refuses two active holders of a slot;
			// the model never produces that, so this is a real fault.
			return "", fmt.Errorf("write member: %w", err)
		}
	}
	return t.ID, nil
}

func (s *Store) upsertIdentity(ctx context.Context, q database.Querier, actorType, actorID, displayName string) error {
	_, err := q.Exec(ctx, `
		INSERT INTO comm_identities (actor_type, actor_id, display_name) VALUES ($1, $2, $3)
		ON CONFLICT (actor_type, actor_id) DO UPDATE SET display_name = EXCLUDED.display_name, updated_at = now()
		WHERE comm_identities.display_name <> EXCLUDED.display_name`, actorType, actorID, displayName)
	if err != nil {
		return fmt.Errorf("write identity: %w", err)
	}
	return nil
}

func (s *Store) insertIdentity(ctx context.Context, q database.Querier, actorType, actorID, displayName string) error {
	_, err := q.Exec(ctx, `INSERT INTO comm_identities (actor_type, actor_id, display_name) VALUES ($1, $2, $3) ON CONFLICT (actor_type, actor_id) DO NOTHING`,
		actorType, actorID, displayName)
	if err != nil {
		return fmt.Errorf("write identity: %w", err)
	}
	return nil
}

// EnsureIdentity records an account that asks for a session before it was
// ever in a thread.
func (s *Store) EnsureIdentity(ctx context.Context, q database.Querier, actorType, actorID, displayName string) error {
	return s.upsertIdentity(ctx, q, actorType, actorID, displayName)
}

// SetIdentityPhoto records the photo the account's own service gives; empty
// clears it. Only writes when it changed.
func (s *Store) SetIdentityPhoto(ctx context.Context, q database.Querier, actorType, actorID, photoURL string) error {
	_, err := q.Exec(ctx, `UPDATE comm_identities SET photo_url = NULLIF($3, ''), updated_at = now()
		WHERE actor_type = $1 AND actor_id = $2 AND photo_url IS DISTINCT FROM NULLIF($3, '')`, actorType, actorID, photoURL)
	if err != nil {
		return fmt.Errorf("write identity photo: %w", err)
	}
	return nil
}

// Identity is a Karryam account's CF Meet link.
type Identity struct {
	ActorType    string
	ActorID      string
	DisplayName  string
	CFMeetUserID string
	PhotoURL     string
}

// Identity loads one identity.
func (s *Store) Identity(ctx context.Context, q database.Querier, actorType, actorID string) (Identity, error) {
	var id Identity
	err := q.QueryRow(ctx, `SELECT actor_type, actor_id, display_name, COALESCE(cfmeet_user_id::text, ''), COALESCE(photo_url, '') FROM comm_identities WHERE actor_type = $1 AND actor_id = $2`,
		actorType, actorID).Scan(&id.ActorType, &id.ActorID, &id.DisplayName, &id.CFMeetUserID, &id.PhotoURL)
	if errors.Is(err, pgx.ErrNoRows) {
		return id, ErrNotFound
	}
	return id, err
}

// SetCFMeetUser links an identity to its CF Meet user. The link never changes
// once set: CF Meet is idempotent on the external id, so a second answer can
// only be the same user.
func (s *Store) SetCFMeetUser(ctx context.Context, q database.Querier, actorType, actorID, userID string) error {
	tag, err := q.Exec(ctx, `UPDATE comm_identities SET cfmeet_user_id = $3, updated_at = now() WHERE actor_type = $1 AND actor_id = $2 AND (cfmeet_user_id IS NULL OR cfmeet_user_id = $3)`,
		actorType, actorID, userID)
	if err != nil {
		return fmt.Errorf("link identity: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("identity %s:%s is linked to a different CF Meet user", actorType, actorID)
	}
	return nil
}

// ---- sync queue ----

// Due is a thread waiting for sync, with the generation being synced.
type Due struct {
	ThreadID   string
	Generation int64
	Attempts   int
}

// ClaimDue leases up to limit threads whose CF Meet state is behind. The lease
// is a pushed-back next_sync_at, so a crashed worker's threads come back on
// their own and several replicas never sync the same thread at once.
func (s *Store) ClaimDue(ctx context.Context, q database.Querier, limit int, lease time.Duration) ([]Due, error) {
	rows, err := q.Query(ctx, `
		UPDATE comm_threads SET next_sync_at = now() + make_interval(secs => $2), sync_attempts = sync_attempts + 1
		WHERE id IN (
			SELECT id FROM comm_threads
			WHERE desired_generation > synced_generation AND next_sync_at <= now()
			ORDER BY next_sync_at LIMIT $1 FOR UPDATE SKIP LOCKED)
		RETURNING id, desired_generation, sync_attempts`, limit, lease.Seconds())
	if err != nil {
		return nil, fmt.Errorf("claim sync: %w", err)
	}
	defer rows.Close()
	var out []Due
	for rows.Next() {
		var d Due
		if err := rows.Scan(&d.ThreadID, &d.Generation, &d.Attempts); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// MarkSynced records that CF Meet matches generation. A later change has a
// higher desired generation and stays due.
func (s *Store) MarkSynced(ctx context.Context, q database.Querier, threadID string, generation int64) error {
	_, err := q.Exec(ctx, `
		UPDATE comm_threads SET synced_generation = GREATEST(synced_generation, $2), sync_attempts = 0, last_sync_error = NULL,
			next_sync_at = CASE WHEN desired_generation > $2 THEN now() ELSE next_sync_at END, updated_at = now()
		WHERE id = $1`, threadID, generation)
	return err
}

// MarkSyncFailed schedules the next attempt. code is a short, secret-free
// reason for operators.
func (s *Store) MarkSyncFailed(ctx context.Context, q database.Querier, threadID string, wait time.Duration, code string) error {
	if len(code) > 200 {
		code = code[:200]
	}
	_, err := q.Exec(ctx, `UPDATE comm_threads SET next_sync_at = now() + make_interval(secs => $2), last_sync_error = $3, updated_at = now() WHERE id = $1`,
		threadID, wait.Seconds(), code)
	return err
}

// SetConversation links a thread to its CF Meet conversation.
func (s *Store) SetConversation(ctx context.Context, q database.Querier, threadID, conversationID string) error {
	tag, err := q.Exec(ctx, `UPDATE comm_threads SET cfmeet_conversation_id = $2, updated_at = now() WHERE id = $1 AND (cfmeet_conversation_id IS NULL OR cfmeet_conversation_id = $2)`,
		threadID, conversationID)
	if err != nil {
		return fmt.Errorf("link conversation: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return fmt.Errorf("thread %s is linked to a different conversation", threadID)
	}
	return nil
}

// MarkPurged turns a deleted thread into a tombstone and forgets its members.
func (s *Store) MarkPurged(ctx context.Context, q database.Querier, threadID string) error {
	if _, err := q.Exec(ctx, `DELETE FROM comm_thread_members WHERE thread_id = $1`, threadID); err != nil {
		return err
	}
	_, err := q.Exec(ctx, `UPDATE comm_threads SET state = 'PURGED', updated_at = now() WHERE id = $1 AND state = 'CLOSED' AND NOT legal_hold`, threadID)
	return err
}

// ---- retention ----

// ExpireViews bumps the generation of closed threads whose viewing window has
// ended, so the sync worker removes their participants from CF Meet. It
// returns how many it marked.
func (s *Store) ExpireViews(ctx context.Context, q database.Querier, now time.Time, limit int) (int64, error) {
	tag, err := q.Exec(ctx, `
		UPDATE comm_threads SET desired_generation = desired_generation + 1, next_sync_at = now(), view_expired = true, updated_at = now()
		WHERE id IN (SELECT id FROM comm_threads WHERE state = 'CLOSED' AND NOT view_expired AND view_until <= $1 ORDER BY view_until LIMIT $2)`, now, limit)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

// DuePurges lists closed threads past purge_after and not under legal hold.
func (s *Store) DuePurges(ctx context.Context, q database.Querier, now time.Time, limit int) ([]threadmodels.Thread, error) {
	rows, err := q.Query(ctx, `SELECT `+threadColumns+` FROM comm_threads WHERE state = 'CLOSED' AND NOT legal_hold AND purge_after <= $1 ORDER BY purge_after LIMIT $2`, now, limit)
	if err != nil {
		return nil, err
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

// ViewExpired reports whether a closed thread's participants were already
// removed for retention.
func (s *Store) ViewExpired(ctx context.Context, q database.Querier, threadID string) (bool, error) {
	var expired bool
	err := q.QueryRow(ctx, `SELECT view_expired FROM comm_threads WHERE id = $1`, threadID).Scan(&expired)
	return expired, err
}

// ---- participant queries ----

// ThreadsFor lists the threads an account is an active member of, newest
// first, hiding closed threads past their viewing window.
func (s *Store) ThreadsFor(ctx context.Context, q database.Querier, actorType, actorID string, now time.Time, limit int) ([]threadmodels.Thread, error) {
	rows, err := q.Query(ctx, `
		SELECT `+prefixed("t")+` FROM comm_threads t
		JOIN comm_thread_members m ON m.thread_id = t.id AND m.actor_type = $1 AND m.actor_id = $2 AND m.state = 'ACTIVE'
		WHERE t.cfmeet_conversation_id IS NOT NULL AND (t.state = 'OPEN' OR (t.state = 'CLOSED' AND t.view_until > $3))
		ORDER BY t.updated_at DESC LIMIT $4`, actorType, actorID, now, limit)
	if err != nil {
		return nil, fmt.Errorf("list threads: %w", err)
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

func prefixed(alias string) string {
	return alias + `.id, ` + alias + `.producer, ` + alias + `.kind, ` + alias + `.source_ref, ` + alias + `.title, ` + alias + `.state, COALESCE(` + alias + `.close_reason, ''), ` +
		alias + `.closed_at, ` + alias + `.view_until, ` + alias + `.purge_after, ` + alias + `.legal_hold, ` + alias + `.last_source_version, COALESCE(` + alias + `.cfmeet_conversation_id::text, '')`
}

// ---- calls ----

// InsertCall records a call placed through a thread.
func (s *Store) InsertCall(ctx context.Context, q database.Querier, callID, threadID string, caller, callee threadmodels.Member) error {
	_, err := q.Exec(ctx, `
		INSERT INTO comm_calls (cfmeet_call_id, thread_id, caller_actor_type, caller_actor_id, callee_actor_type, callee_actor_id, state)
		VALUES ($1, $2, $3, $4, $5, $6, 'ACTIVE') ON CONFLICT (cfmeet_call_id) DO NOTHING`,
		callID, threadID, caller.ActorType, caller.ActorID, callee.ActorType, callee.ActorID)
	return err
}

// CallRecord is a call placed through a thread.
type CallRecord struct {
	ID         string
	CallerType string
	CallerID   string
	CalleeType string
	CalleeID   string
}

// Involves reports whether the account is on the call.
func (c CallRecord) Involves(actorType, actorID string) bool {
	return (c.CallerType == actorType && c.CallerID == actorID) || (c.CalleeType == actorType && c.CalleeID == actorID)
}

// ActiveCalls lists calls of a thread not yet known to have ended.
func (s *Store) ActiveCalls(ctx context.Context, q database.Querier, threadID string) ([]CallRecord, error) {
	rows, err := q.Query(ctx, `SELECT cfmeet_call_id::text, caller_actor_type, caller_actor_id, callee_actor_type, callee_actor_id
		FROM comm_calls WHERE thread_id = $1 AND state = 'ACTIVE'`, threadID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []CallRecord
	for rows.Next() {
		var c CallRecord
		if err := rows.Scan(&c.ID, &c.CallerType, &c.CallerID, &c.CalleeType, &c.CalleeID); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// ActiveCallsFor lists the calls an account is on that are not yet known to
// have ended.
func (s *Store) ActiveCallsFor(ctx context.Context, q database.Querier, actorType, actorID string) ([]CallRecord, error) {
	rows, err := q.Query(ctx, `SELECT cfmeet_call_id::text, caller_actor_type, caller_actor_id, callee_actor_type, callee_actor_id
		FROM comm_calls WHERE state = 'ACTIVE'
		  AND ((caller_actor_type = $1 AND caller_actor_id = $2) OR (callee_actor_type = $1 AND callee_actor_id = $2))`, actorType, actorID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []CallRecord
	for rows.Next() {
		var c CallRecord
		if err := rows.Scan(&c.ID, &c.CallerType, &c.CallerID, &c.CalleeType, &c.CalleeID); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// ActiveCall loads a call not yet known to have ended, with its thread.
func (s *Store) ActiveCall(ctx context.Context, q database.Querier, callID string) (CallRecord, string, error) {
	var c CallRecord
	var threadID string
	err := q.QueryRow(ctx, `SELECT cfmeet_call_id::text, thread_id::text, caller_actor_type, caller_actor_id, callee_actor_type, callee_actor_id
		FROM comm_calls WHERE cfmeet_call_id = $1 AND state = 'ACTIVE'`, callID).Scan(&c.ID, &threadID, &c.CallerType, &c.CallerID, &c.CalleeType, &c.CalleeID)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, "", ErrNotFound
	}
	return c, threadID, err
}

// LockOpenThread locks a thread for a call. Closing it waits for the call to
// be recorded, so the close always sees and ends it.
func (s *Store) LockOpenThread(ctx context.Context, q database.Querier, id string) (threadmodels.Thread, []threadmodels.Member, error) {
	t, err := scanThread(q.QueryRow(ctx, `SELECT `+threadColumns+` FROM comm_threads WHERE id = $1 FOR SHARE`, id))
	if err != nil {
		return t, nil, err
	}
	members, err := s.Members(ctx, q, id)
	return t, members, err
}

// MarkCallEnded records that a call finished.
func (s *Store) MarkCallEnded(ctx context.Context, q database.Querier, callID string) error {
	_, err := q.Exec(ctx, `UPDATE comm_calls SET state = 'ENDED', ended_at = now() WHERE cfmeet_call_id = $1 AND state = 'ACTIVE'`, callID)
	return err
}

// ---- access log ----

// Access is one access-log entry.
type Access struct {
	Caller      string
	Action      string
	ActorType   string
	ActorID     string
	OperatorRef string
	ThreadID    string
	Detail      map[string]any
}

// Log appends an access-log entry.
func (s *Store) Log(ctx context.Context, q database.Querier, a Access) error {
	detail, err := json.Marshal(a.Detail)
	if err != nil || a.Detail == nil {
		detail = []byte("{}")
	}
	var thread any
	if a.ThreadID != "" {
		thread = a.ThreadID
	}
	_, err = q.Exec(ctx, `INSERT INTO comm_access_log (caller, action, actor_type, actor_id, operator_ref, thread_id, detail) VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		a.Caller, a.Action, a.ActorType, a.ActorID, a.OperatorRef, thread, detail)
	if err != nil {
		return fmt.Errorf("write access log: %w", err)
	}
	return nil
}
