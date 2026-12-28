// Package driverlink joins one driver account to the driver's accounts in each
// mode (taxi, dispatch, hauling) inside the combined driver-service process.
//
// Every mode keeps its own accounts, tokens and rules. The driver account (the
// driver module) holds one sign-in and a list of which mode account belongs to
// which driver. This package is where the two meet:
//
//   - each mode registers a Mode: how to find, create and check one of its
//     accounts, and how to issue its own access token for one;
//   - the driver module registers an Identity: how to check a driver token and
//     look up links.
//
// With both in place the host can take a request carrying a driver token,
// work out the mode account server-side, and hand the mode a token of its own
// (Translate), and a mode can ask, before putting an account online, whether
// the same driver is busy in another mode (GoOnline).
//
// A mode run on its own has no Registry: FromContext returns nil, and every
// method on a nil *Registry does nothing, so the mode behaves exactly as its
// old service did.
package driverlink

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"sort"
	"sync"
	"time"

	"github.com/google/uuid"
)

// Line is a mode, as stored in the driver account's links.
type Line string

const (
	Taxi     Line = "taxi"
	Dispatch Line = "dispatch"
	Hauling  Line = "hauling"
)

// Lines are every mode, in display order.
var Lines = []Line{Taxi, Dispatch, Hauling}

// Valid reports whether l is a known mode.
func (l Line) Valid() bool {
	for _, known := range Lines {
		if l == known {
			return true
		}
	}
	return false
}

// Label is the mode's name as drivers see it.
func (l Line) Label() string {
	switch l {
	case Taxi:
		return "Taxi"
	case Dispatch:
		return "Bike delivery"
	case Hauling:
		return "Haulage"
	}
	return string(l)
}

// Account is one mode account, as much as linking needs.
type Account struct {
	ProviderID string
	Phone      string
	Email      string
	FirstName  string
	LastName   string
	PhotoURL   string
}

// Presence is what a mode knows about one of its accounts right now.
type Presence struct {
	// Online: the account is available for new work in that mode.
	Online bool
	// ActiveJob: the account has accepted work that is not finished.
	ActiveJob bool
}

// Busy reports whether the account is online or working.
func (p Presence) Busy() bool { return p.Online || p.ActiveJob }

// Access is a mode access token issued for a linked account.
type Access struct {
	Token     string
	ExpiresAt time.Time
	// Extras are the extra fields that mode's own sign-in returns
	// (provider_mode, corporate_context, ...), passed to the app unchanged.
	Extras map[string]any
}

// Mode is what a mode offers the driver account.
type Mode interface {
	// FindByPhone and FindByEmail return the mode's account holding a
	// normalized phone number or lowercase email, if any.
	FindByPhone(ctx context.Context, phone string) (Account, bool, error)
	FindByEmail(ctx context.Context, email string) (Account, bool, error)
	// Enroll returns the mode's account for a phone (or, with no phone, an
	// email) that the driver has proved they own, creating it exactly as the
	// mode's own sign-in creates an account for a new number.
	Enroll(ctx context.Context, phone, email string) (Account, error)
	// Access runs the checks the mode's own sign-in runs for an account and
	// issues the mode's access token for it. sessionID is the driver
	// session the token belongs to.
	Access(ctx context.Context, providerID, sessionID string) (Access, error)
	// Presence reports whether the account is online or working now.
	Presence(ctx context.Context, providerID string) (Presence, error)
	// EndSession revokes what Access set up for a driver session (the mode
	// session its tokens name), so mode features that check the session,
	// such as chat, stop at once when the driver signs out.
	EndSession(ctx context.Context, sessionID string) error
	// ListAccounts pages through every mode account in id order, starting
	// after afterID ("" for the first page). The link backfill uses it.
	ListAccounts(ctx context.Context, afterID string, limit int) ([]Account, error)
}

// ModeSessionID is the id of the mode session a mode creates for a driver
// session. It is derived, not stored, so every replica arrives at the same
// row and signing out can find it again.
func ModeSessionID(driverSessionID string, line Line) string {
	return uuid.NewSHA1(modeSessionNamespace, []byte(string(line)+":"+driverSessionID)).String()
}

var modeSessionNamespace = uuid.MustParse("6f0b8a3e-2a51-4c55-9a52-1d7f6a0e0d11")

// Session is a checked driver access token.
type Session struct {
	DriverID  string
	SessionID string
	ExpiresAt time.Time
}

// Identity is the driver account side.
type Identity interface {
	// Authenticate checks a driver access token and that its session is
	// still live.
	Authenticate(ctx context.Context, token string) (Session, error)
	// ModeAccount returns the mode account linked to a driver.
	ModeAccount(ctx context.Context, driverID string, line Line) (string, bool, error)
	// LinkedAccounts returns every mode account linked to a driver.
	LinkedAccounts(ctx context.Context, driverID string) (map[Line]string, error)
	// DriverFor returns the driver a mode account is linked to.
	DriverFor(ctx context.Context, line Line, providerID string) (string, bool, error)
	// LockDriver serializes going online for one driver across modes and
	// replicas. Call release when the online write is done.
	LockDriver(ctx context.Context, driverID string) (release func(), err error)
}

// Registry holds the modes and the driver account of one process.
type Registry struct {
	mu       sync.RWMutex
	modes    map[Line]Mode
	identity Identity
	access   *accessCache
	now      func() time.Time
}

// New returns an empty registry.
func New() *Registry {
	return &Registry{modes: map[Line]Mode{}, access: newAccessCache(), now: time.Now}
}

// RegisterMode adds a mode. Registering a line twice is a programming error.
func (r *Registry) RegisterMode(line Line, mode Mode) {
	if r == nil || mode == nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, exists := r.modes[line]; exists {
		panic(fmt.Sprintf("driverlink: mode %s registered twice", line))
	}
	r.modes[line] = mode
}

// RegisterIdentity sets the driver account side.
func (r *Registry) RegisterIdentity(identity Identity) {
	if r == nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.identity = identity
}

// Mode returns a registered mode.
func (r *Registry) Mode(line Line) (Mode, bool) {
	if r == nil {
		return nil, false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	m, ok := r.modes[line]
	return m, ok
}

// Lines returns the registered modes in display order.
func (r *Registry) Lines() []Line {
	if r == nil {
		return nil
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]Line, 0, len(r.modes))
	for _, l := range Lines {
		if _, ok := r.modes[l]; ok {
			out = append(out, l)
		}
	}
	return out
}

func (r *Registry) identityOrNil() Identity {
	if r == nil {
		return nil
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.identity
}

// Forget drops what the registry remembers about a driver session (its
// issued mode tokens) and asks every mode to end the session it made for it.
// The driver module calls it when a session is signed out or rotated. A mode
// that cannot end its session is logged and skipped: its tokens expire on
// their own within minutes, and the driver token can no longer obtain more.
func (r *Registry) Forget(ctx context.Context, sessionID string) {
	if r == nil {
		return
	}
	r.access.forgetSession(sessionID)
	r.mu.RLock()
	modes := make(map[Line]Mode, len(r.modes))
	for l, m := range r.modes {
		modes[l] = m
	}
	r.mu.RUnlock()
	for line, mode := range modes {
		if err := mode.EndSession(ctx, sessionID); err != nil {
			log.Printf("driverlink: %s could not end the mode session for a driver session: %v", line, err)
		}
	}
}

type contextKey struct{}

// WithRegistry returns ctx carrying r.
func WithRegistry(ctx context.Context, r *Registry) context.Context {
	return context.WithValue(ctx, contextKey{}, r)
}

// FromContext returns the registry in ctx, or nil when a mode runs alone.
func FromContext(ctx context.Context) *Registry {
	r, _ := ctx.Value(contextKey{}).(*Registry)
	return r
}

func sortedLines(m map[Line]string) []Line {
	out := make([]Line, 0, len(m))
	for l := range m {
		out = append(out, l)
	}
	sort.Slice(out, func(i, j int) bool { return out[i] < out[j] })
	return out
}

// ExtrasFrom turns a mode's sign-in result into Access.Extras: every field
// the result serializes except the tokens themselves, which the driver
// account replaces.
func ExtrasFrom(result any) map[string]any {
	raw, err := json.Marshal(result)
	if err != nil {
		return nil
	}
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil
	}
	for _, key := range []string{"access_token", "refresh_token", "expires_in", "expires_in_seconds", "token_type"} {
		delete(out, key)
	}
	return out
}
