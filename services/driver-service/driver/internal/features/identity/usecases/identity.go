package usecases

import (
	"context"
	"errors"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/models"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// The Service is the driver-account side of driverlink.
var _ driverlink.Identity = (*Service)(nil)

func (s *Service) ModeAccount(ctx context.Context, driverID string, line driverlink.Line) (string, bool, error) {
	e, err := s.repo.EnrollmentFor(ctx, s.repo.DB(), driverID, line)
	if errors.Is(err, models.ErrNotFound) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return e.ModeProviderID, true, nil
}

func (s *Service) LinkedAccounts(ctx context.Context, driverID string) (map[driverlink.Line]string, error) {
	enrollments, err := s.repo.Enrollments(ctx, driverID)
	if err != nil {
		return nil, err
	}
	out := make(map[driverlink.Line]string, len(enrollments))
	for _, e := range enrollments {
		out[e.ServiceLine] = e.ModeProviderID
	}
	return out, nil
}

func (s *Service) DriverFor(ctx context.Context, line driverlink.Line, providerID string) (string, bool, error) {
	driverID, err := s.repo.DriverForAccount(ctx, s.repo.DB(), line, providerID)
	if errors.Is(err, models.ErrNotFound) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return driverID, true, nil
}

// onlineLockSeed keeps this lock's keys apart from the modes' own advisory
// locks in the same database.
const onlineLockSeed = 5150

// LockDriver takes a session-level advisory lock for one driver on a
// dedicated connection, so going online is serialized across modes and
// replicas. The lock ends with release, or when the connection closes.
func (s *Service) LockDriver(ctx context.Context, driverID string) (func(), error) {
	conn, err := s.repo.DB().Acquire(ctx)
	if err != nil {
		return nil, err
	}
	key := "driver-online:" + driverID
	if _, err := conn.Exec(ctx, `SELECT pg_advisory_lock(hashtextextended($1, $2))`, key, onlineLockSeed); err != nil {
		conn.Release()
		return nil, err
	}
	return func() {
		// Unlock with a fresh context: the request's may already be done.
		if _, err := conn.Exec(context.Background(), `SELECT pg_advisory_unlock(hashtextextended($1, $2))`, key, onlineLockSeed); err != nil {
			// A connection that failed to unlock must not go back to the
			// pool still holding the lock.
			_ = conn.Conn().Close(context.Background())
		}
		conn.Release()
	}, nil
}
