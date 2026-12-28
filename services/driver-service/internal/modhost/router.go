package modhost

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"sort"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/fleetevents"
)

// Ownership decides which mode serves a path. Taxi and hauling keep every
// route under their own prefixes, and so does the driver account (one sign-in
// across modes); dispatch, which predates the per-service prefix convention,
// owns everything else.
var ownedPrefixes = map[string][]string{
	"taxi":    {"/api/v1/taxi", "/internal/taxi"},
	"hauling": {"/api/v1/hauling", "/internal/hauling"},
	"driver":  {"/api/v1/driver", "/internal/driver"},
}

// Translator rewrites a request before the mode that owns it sees it. The
// combined host uses it to swap a driver-account token for the owning mode's
// own token (see internal/driverlink). It returns the request unchanged when
// there is nothing to do; an error is written to the caller as the response
// and the mode is never called.
type Translator func(req *http.Request, mode string) (*http.Request, error)

const defaultOwner = "dispatch"

// fanOutPaths are root routes every mode registers for itself. A request on
// one of them goes to every mode that registered it.
//
// Fleet delivers each event to every subscribed service at
// /internal/fleet-events/v1/events, signed with that subscriber's own
// secret. Each mode keeps its own inbox and its own restriction processor,
// so each one decides what an event means to it and skips one it has
// already seen.
var fanOutPaths = map[Route]bool{
	{Method: http.MethodPost, Path: fleetevents.IngestPath}: true,
}

// hostPaths are answered by the host for all modes together.
var hostPaths = map[Route]bool{
	{Method: http.MethodGet, Path: "/health"}: true,
	{Method: http.MethodGet, Path: "/ready"}:  true,
}

// ownerOf returns the mode that owns path.
func ownerOf(path string) string {
	for mode, prefixes := range ownedPrefixes {
		for _, prefix := range prefixes {
			if path == prefix || strings.HasPrefix(path, prefix+"/") {
				return mode
			}
		}
	}
	return defaultOwner
}

// CheckOwnership fails when a mode registered a route that the router would
// send to another mode. Two modes registering the same route therefore
// fails too, unless the route is a fan-out or host route.
func CheckOwnership(modules []*Module) error {
	var problems []string
	for _, m := range modules {
		for _, r := range m.Routes {
			if hostPaths[r] || fanOutPaths[r] {
				continue
			}
			if owner := ownerOf(r.Path); owner != m.Name {
				problems = append(problems, fmt.Sprintf("%s registered %s %s, which belongs to %s", m.Name, r.Method, r.Path, owner))
			}
		}
	}
	if len(problems) > 0 {
		sort.Strings(problems)
		return fmt.Errorf("route ownership: %s", strings.Join(problems, "; "))
	}
	return nil
}

// Router serves every mode from one listener.
type Router struct {
	modules   map[string]*Module
	order     []*Module
	translate Translator
}

// WithTranslator sets the hook run before a request reaches its mode. It is
// not run for host routes (/health, /ready) or fan-out routes, which carry
// service signatures, not driver tokens.
func (r *Router) WithTranslator(t Translator) *Router {
	r.translate = t
	return r
}

// NewRouter builds the combined router. Call CheckOwnership first.
func NewRouter(modules []*Module) *Router {
	r := &Router{modules: map[string]*Module{}, order: modules}
	for _, m := range modules {
		r.modules[m.Name] = m
	}
	return r
}

func (r *Router) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	route := Route{Method: req.Method, Path: req.URL.Path}
	switch {
	case route == Route{Method: http.MethodGet, Path: "/health"}:
		r.health(w)
		return
	case route == Route{Method: http.MethodGet, Path: "/ready"}:
		r.ready(w, req)
		return
	case fanOutPaths[route]:
		r.fanOut(w, req)
		return
	}
	m := r.modules[ownerOf(req.URL.Path)]
	if m == nil {
		writeJSON(w, http.StatusNotFound, map[string]any{
			"success": false,
			"error":   map[string]any{"code": "not_found", "message": "This route is not served here."},
		})
		return
	}
	if r.translate != nil {
		translated, err := r.translate(req, m.Name)
		if err != nil {
			writeError(w, err)
			return
		}
		req = translated
	}
	m.Handler.ServeHTTP(w, req)
}

// writeError writes err in the platform's error envelope.
func writeError(w http.ResponseWriter, err error) {
	appErr := apperrors.From(err)
	writeJSON(w, appErr.Status, map[string]any{
		"success": false,
		"error":   map[string]any{"code": appErr.Code, "message": appErr.Message},
	})
}

func (r *Router) names() []string {
	out := make([]string, 0, len(r.order))
	for _, m := range r.order {
		out = append(out, m.Name)
	}
	return out
}

func (r *Router) health(w http.ResponseWriter) {
	writeJSON(w, http.StatusOK, map[string]any{
		"success": true,
		"service": "driver-service",
		"status":  "ok",
		"modes":   r.names(),
	})
}

// ready asks every mode's own /ready, so each keeps its exact checks.
func (r *Router) ready(w http.ResponseWriter, req *http.Request) {
	status := http.StatusOK
	modes := map[string]any{}
	for _, m := range r.order {
		ctx, cancel := context.WithTimeout(req.Context(), 5*time.Second)
		probe := httptest.NewRequestWithContext(ctx, http.MethodGet, "/ready", nil)
		rec := httptest.NewRecorder()
		m.Handler.ServeHTTP(rec, probe)
		cancel()
		var body any
		_ = json.Unmarshal(rec.Body.Bytes(), &body)
		modes[m.Name] = map[string]any{"status": rec.Code, "body": body}
		if rec.Code != http.StatusOK {
			status = http.StatusServiceUnavailable
		}
	}
	writeJSON(w, status, map[string]any{
		"success": status == http.StatusOK,
		"service": "driver-service",
		"status":  map[bool]string{true: "ready", false: "not_ready"}[status == http.StatusOK],
		"modes":   modes,
	})
}

// fanOut replays one request to every mode that registered its route.
//
// A mode that refuses the caller's signature (401/403) was not the one the
// delivery was signed for and is left out. Of the rest, a retryable failure
// (5xx) wins, so the sender retries and every mode gets the event again
// (each skips what it already applied); then a permanent rejection (4xx);
// otherwise the first success is returned.
func (r *Router) fanOut(w http.ResponseWriter, req *http.Request) {
	body, err := io.ReadAll(io.LimitReader(req.Body, fleetevents.MaxBodyBytes+1))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"success": false, "error": map[string]any{"code": "bad_request", "message": "The body could not be read."}})
		return
	}
	route := Route{Method: req.Method, Path: req.URL.Path}
	var answered, refused []*httptest.ResponseRecorder
	for _, m := range r.order {
		if !hasRoute(m, route) {
			continue
		}
		clone := req.Clone(req.Context())
		clone.Body = io.NopCloser(bytes.NewReader(body))
		clone.ContentLength = int64(len(body))
		rec := httptest.NewRecorder()
		m.Handler.ServeHTTP(rec, clone)
		if rec.Code == http.StatusUnauthorized || rec.Code == http.StatusForbidden {
			refused = append(refused, rec)
			continue
		}
		answered = append(answered, rec)
	}
	pick := func(match func(int) bool) *httptest.ResponseRecorder {
		for _, rec := range answered {
			if match(rec.Code) {
				return rec
			}
		}
		return nil
	}
	chosen := pick(func(c int) bool { return c >= 500 })
	if chosen == nil {
		chosen = pick(func(c int) bool { return c >= 400 })
	}
	if chosen == nil && len(answered) > 0 {
		chosen = answered[0]
	}
	if chosen == nil && len(refused) > 0 {
		chosen = refused[0]
	}
	if chosen == nil {
		writeJSON(w, http.StatusNotFound, map[string]any{"success": false, "error": map[string]any{"code": "not_found", "message": "No mode receives this route."}})
		return
	}
	for k, v := range chosen.Header() {
		w.Header()[k] = v
	}
	w.WriteHeader(chosen.Code)
	_, _ = w.Write(chosen.Body.Bytes())
}

func hasRoute(m *Module, route Route) bool {
	for _, r := range m.Routes {
		if r == route {
			return true
		}
	}
	return false
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
