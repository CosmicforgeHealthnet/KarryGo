package driverlink

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"time"

	"cosmicforge/logistics/shared/go/apperrors"
)

// Driver tokens carry this role and service. No mode issues either value, so
// a token claiming them is always a driver-account token.
const (
	TokenRole    = "driver"
	TokenService = "driver"
)

// CodeNotEnrolled is the error code for a mode route the driver has not
// joined.
const CodeNotEnrolled apperrors.Code = "not_enrolled"

// accessRefreshMargin is how long before a cached mode token expires that a
// new one is issued, so a token never expires in the middle of a request.
const accessRefreshMargin = 30 * time.Second

// tokenQueryParam is the query parameter websocket routes read a token from
// (browsers and many clients cannot set headers on a websocket handshake).
const tokenQueryParam = "token"

// IsDriverToken reports whether token claims to be a driver-account token. It
// only reads the claims, without checking the signature; Authenticate does
// that. Anything else (a mode's own token, garbage) is left for the mode.
func IsDriverToken(token string) bool {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return false
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return false
	}
	var claims struct {
		Role    string `json:"role"`
		Service string `json:"service"`
	}
	if err := json.Unmarshal(raw, &claims); err != nil {
		return false
	}
	return claims.Role == TokenRole && claims.Service == TokenService
}

// Translate lets a request signed in with a driver token reach a mode route.
//
// The mode account is looked up server-side from the driver's links, never
// taken from the request, and the request continues with a token that mode
// issued itself, in its own format. The mode therefore checks it exactly as
// it checks a token from its own sign-in, and no mode code changes. Requests
// without a driver token pass through untouched, so every existing app keeps
// working.
//
// Both the Authorization header and the ?token= query parameter (websocket
// routes) are handled.
func (r *Registry) Translate(req *http.Request, mode string) (*http.Request, error) {
	line := Line(mode)
	if !line.Valid() {
		return req, nil
	}
	headerToken := bearerToken(req)
	queryToken := strings.TrimSpace(req.URL.Query().Get(tokenQueryParam))
	inHeader := headerToken != "" && IsDriverToken(headerToken)
	inQuery := queryToken != "" && IsDriverToken(queryToken)
	if !inHeader && !inQuery {
		return req, nil
	}
	token := headerToken
	if !inHeader {
		token = queryToken
	}

	identity := r.identityOrNil()
	if identity == nil {
		return nil, apperrors.Unauthorized("Driver sign-in is not available here.", nil)
	}
	session, err := identity.Authenticate(req.Context(), token)
	if err != nil {
		return nil, err
	}
	access, err := r.ModeAccess(req.Context(), session, line)
	if err != nil {
		return nil, err
	}

	out := req.Clone(req.Context())
	if inHeader {
		out.Header.Set("Authorization", "Bearer "+access.Token)
	}
	if inQuery {
		query := out.URL.Query()
		query.Set(tokenQueryParam, access.Token)
		out.URL.RawQuery = query.Encode()
		out.RequestURI = out.URL.RequestURI()
	}
	return out, nil
}

// ModeAccess returns a mode token for a signed-in driver's account in line,
// reusing one issued earlier in the same session while it is still fresh.
func (r *Registry) ModeAccess(ctx context.Context, session Session, line Line) (Access, error) {
	key := session.SessionID + "|" + string(line)
	now := r.now()
	if cached, ok := r.access.get(key, now); ok {
		return cached, nil
	}
	identity := r.identityOrNil()
	if identity == nil {
		return Access{}, apperrors.Unauthorized("Driver sign-in is not available here.", nil)
	}
	providerID, linked, err := identity.ModeAccount(ctx, session.DriverID, line)
	if err != nil {
		return Access{}, apperrors.Unavailable("Your driver account could not be checked. Please try again.", err)
	}
	if !linked {
		e := apperrors.Forbidden(fmt.Sprintf("You haven't joined %s yet.", line.Label()), nil)
		e.Code = CodeNotEnrolled
		e.Details = map[string]any{"service_line": string(line)}
		return Access{}, e
	}
	mode, ok := r.Mode(line)
	if !ok {
		return Access{}, apperrors.Unavailable(fmt.Sprintf("%s is not available right now.", line.Label()), nil)
	}
	access, err := mode.Access(ctx, providerID, session.SessionID)
	if err != nil {
		return Access{}, err
	}
	keepUntil := access.ExpiresAt
	if !session.ExpiresAt.IsZero() && session.ExpiresAt.Before(keepUntil) {
		keepUntil = session.ExpiresAt
	}
	r.access.put(key, session.SessionID, access, keepUntil)
	return access, nil
}

func bearerToken(req *http.Request) string {
	header := req.Header.Get("Authorization")
	fields := strings.Fields(header)
	if len(fields) != 2 || !strings.EqualFold(fields[0], "Bearer") {
		return ""
	}
	return fields[1]
}

// accessCache keeps issued mode tokens in memory, per driver session and mode.
// It is only an optimisation: every entry can be issued again.
type accessCache struct {
	mu      sync.Mutex
	entries map[string]accessEntry
	puts    int
}

type accessEntry struct {
	access    Access
	sessionID string
	keepUntil time.Time
}

func newAccessCache() *accessCache {
	return &accessCache{entries: map[string]accessEntry{}}
}

func (c *accessCache) get(key string, now time.Time) (Access, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	entry, ok := c.entries[key]
	if !ok || !now.Add(accessRefreshMargin).Before(entry.keepUntil) {
		return Access{}, false
	}
	return entry.access, true
}

func (c *accessCache) put(key, sessionID string, access Access, keepUntil time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.entries[key] = accessEntry{access: access, sessionID: sessionID, keepUntil: keepUntil}
	c.puts++
	if c.puts%256 == 0 {
		now := time.Now()
		for k, e := range c.entries {
			if !now.Before(e.keepUntil) {
				delete(c.entries, k)
			}
		}
	}
}

func (c *accessCache) forgetSession(sessionID string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for k, e := range c.entries {
		if e.sessionID == sessionID {
			delete(c.entries, k)
		}
	}
}
