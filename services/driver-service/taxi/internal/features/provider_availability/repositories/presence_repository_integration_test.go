package availabilityrepositories

import (
	"context"
	"testing"
	"time"
)

func TestPresence_ExtendsWhileHeardFromAndSplitsAfterSilence(t *testing.T) {
	db := testDB(t)
	repo := NewPostgresOperationalStateRepository(db)
	providerID := seedProvider(t, db)
	ctx := context.Background()
	const gap = 90 * time.Second

	touch := func() {
		t.Helper()
		if err := repo.TouchPresence(ctx, providerID, gap); err != nil {
			t.Fatalf("TouchPresence: %v", err)
		}
	}
	// age moves everything recorded so far into the past.
	age := func(seconds int) {
		t.Helper()
		if _, err := db.Exec(ctx, `UPDATE provider_presence_windows
			SET started_at = started_at - make_interval(secs => $2), last_seen_at = last_seen_at - make_interval(secs => $2)
			WHERE provider_id = $1`, providerID, seconds); err != nil {
			t.Fatalf("age: %v", err)
		}
	}
	list := func() []PresenceWindow {
		t.Helper()
		got, since, err := repo.ListPresence(ctx, providerID, time.Now().Add(-24*time.Hour), time.Now().Add(time.Minute))
		if err != nil {
			t.Fatalf("ListPresence: %v", err)
		}
		if since.IsZero() {
			t.Fatal("recorded-since is zero after a touch")
		}
		return got
	}

	touch()
	touch() // too soon to rewrite, and must not open a second window
	if n := countPresence(t, repo, providerID); n != 1 {
		t.Fatalf("windows = %d, want 1", n)
	}
	age(30)
	touch() // a normal heartbeat later: same window, 30s long
	got := list()
	if len(got) != 1 || got[0].LastSeenAt.Sub(got[0].StartedAt).Round(time.Second) != 30*time.Second {
		t.Fatalf("windows = %+v, want one of 30s", got)
	}
	age(3600)
	touch() // an hour of silence: new window, the hour is in neither
	if got = list(); len(got) != 2 {
		t.Fatalf("windows = %+v, want 2 after a long silence", got)
	}
}

func countPresence(t *testing.T, repo *PostgresOperationalStateRepository, providerID string) int {
	t.Helper()
	var n int
	if err := repo.db.QueryRow(context.Background(), `SELECT count(*) FROM provider_presence_windows WHERE provider_id = $1`, providerID).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	return n
}
