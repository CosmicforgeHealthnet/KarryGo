package availabilityrepositories

import (
	"context"
	"time"
)

// presenceWriteInterval bounds how often a run of heartbeats rewrites its row:
// on-trip heartbeats arrive every few seconds and need no finer record.
const presenceWriteInterval = 20 * time.Second

// PresenceWindow is one unbroken run of heartbeats from a driver's app.
type PresenceWindow struct {
	StartedAt  time.Time
	LastSeenAt time.Time
}

// TouchPresence records that the driver's app was heard from now. A contact
// within maxGap of the last one extends that window; a longer silence starts a
// new one, so the silence itself is never counted as online time.
//
// Two simultaneous first contacts may open two overlapping windows. That is
// harmless: readers take the union.
func (r *PostgresOperationalStateRepository) TouchPresence(ctx context.Context, providerID string, maxGap time.Duration) error {
	_, err := r.db.Exec(ctx, `
		WITH latest AS (
			SELECT id, last_seen_at FROM provider_presence_windows
			 WHERE provider_id = $1
			 ORDER BY last_seen_at DESC LIMIT 1
		), extended AS (
			UPDATE provider_presence_windows p
			   SET last_seen_at = now()
			  FROM latest
			 WHERE p.id = latest.id
			   AND latest.last_seen_at >= now() - make_interval(secs => $2)
			   AND latest.last_seen_at <  now() - make_interval(secs => $3)
		)
		INSERT INTO provider_presence_windows (provider_id)
		SELECT $1
		 WHERE NOT EXISTS (
			SELECT 1 FROM latest WHERE last_seen_at >= now() - make_interval(secs => $2)
		 )
	`, providerID, maxGap.Seconds(), presenceWriteInterval.Seconds())
	return err
}

// ListPresence returns the driver's presence windows overlapping [from, until],
// oldest first, and when presence recording began for the service as a whole
// (zero if it never has). Before that instant, missing windows mean "not
// recorded", not "not there".
func (r *PostgresOperationalStateRepository) ListPresence(ctx context.Context, providerID string, from, until time.Time) ([]PresenceWindow, time.Time, error) {
	var since *time.Time
	if err := r.db.QueryRow(ctx, `SELECT min(started_at) FROM provider_presence_windows`).Scan(&since); err != nil {
		return nil, time.Time{}, err
	}
	if since == nil {
		return nil, time.Time{}, nil
	}
	rows, err := r.db.Query(ctx, `
		SELECT started_at, last_seen_at FROM provider_presence_windows
		 WHERE provider_id = $1 AND last_seen_at > $2 AND started_at < $3
		 ORDER BY started_at ASC
	`, providerID, from, until)
	if err != nil {
		return nil, time.Time{}, err
	}
	defer rows.Close()
	var out []PresenceWindow
	for rows.Next() {
		var w PresenceWindow
		if err := rows.Scan(&w.StartedAt, &w.LastSeenAt); err != nil {
			return nil, time.Time{}, err
		}
		out = append(out, w)
	}
	return out, *since, rows.Err()
}
