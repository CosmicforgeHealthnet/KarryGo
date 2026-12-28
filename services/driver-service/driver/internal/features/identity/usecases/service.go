// Package usecases is the driver account's business workflow: one sign-in,
// the links to the driver's mode accounts, and joining a new mode.
package usecases

import (
	"context"
	"sync"
	"time"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/repositories"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/outbox"
)

// OTPSender delivers a sign-in code to the identifier it was issued for.
type OTPSender interface {
	SendLoginCode(ctx context.Context, identifierType, identifier, code string) error
}

// Logger receives what the service wants an operator to see.
type Logger interface {
	Printf(format string, args ...any)
}

type Options struct {
	Repo     *repositories.Postgres
	Outbox   *outbox.Store
	Registry *driverlink.Registry

	AccessTokenSecret  []byte
	RefreshTokenSecret []byte
	OTPSecret          []byte
	AccessTokenTTL     time.Duration
	RefreshTokenTTL    time.Duration

	OTPTTL         time.Duration
	OTPMaxAttempts int
	OTPRateWindow  time.Duration
	OTPMaxRequests int
	OTPDebug       bool

	TestLogin *sharedauth.TestLogin
	OTPSender OTPSender
	Logger    Logger
}

type Service struct {
	repo     *repositories.Postgres
	outbox   *outbox.Store
	registry *driverlink.Registry

	signer        *sharedauth.TokenSigner
	refreshSecret []byte
	otpSecret     []byte

	accessTTL  time.Duration
	refreshTTL time.Duration

	otpTTL         time.Duration
	otpMaxAttempts int
	otpRateWindow  time.Duration
	otpMaxRequests int
	otpDebug       bool

	testLogin *sharedauth.TestLogin
	otpSender OTPSender
	log       Logger
	now       func() time.Time

	// liveSessions remembers recent session checks so a driver token does
	// not cost a database read on every request. Sign-out removes the entry
	// at once in this process; other replicas notice within liveSessionTTL.
	liveMu       sync.Mutex
	liveSessions map[string]liveEntry
}

type liveEntry struct {
	driverID  string
	checkedAt time.Time
}

// liveSessionTTL bounds how long a signed-out session can still be used on
// another replica.
const liveSessionTTL = 15 * time.Second

type nopLogger struct{}

func (nopLogger) Printf(string, ...any) {}

func NewService(opts Options) *Service {
	log := opts.Logger
	if log == nil {
		log = nopLogger{}
	}
	return &Service{
		repo:           opts.Repo,
		outbox:         opts.Outbox,
		registry:       opts.Registry,
		signer:         sharedauth.NewTokenSigner(opts.AccessTokenSecret),
		refreshSecret:  opts.RefreshTokenSecret,
		otpSecret:      opts.OTPSecret,
		accessTTL:      opts.AccessTokenTTL,
		refreshTTL:     opts.RefreshTokenTTL,
		otpTTL:         opts.OTPTTL,
		otpMaxAttempts: opts.OTPMaxAttempts,
		otpRateWindow:  opts.OTPRateWindow,
		otpMaxRequests: opts.OTPMaxRequests,
		otpDebug:       opts.OTPDebug,
		testLogin:      opts.TestLogin,
		otpSender:      opts.OTPSender,
		log:            log,
		now:            time.Now,
		liveSessions:   map[string]liveEntry{},
	}
}

// WithClock replaces the clock (tests).
func (s *Service) WithClock(now func() time.Time) *Service {
	s.now = now
	s.signer = s.signer.WithClock(now)
	return s
}
