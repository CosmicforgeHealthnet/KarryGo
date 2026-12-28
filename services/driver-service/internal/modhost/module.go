// Package modhost runs the driver modes (taxi, dispatch, hauling) as one
// process.
//
// Each mode builds a Module: its complete HTTP engine (with its own
// middleware, /health and /ready), its background workers, and what to
// release on shutdown. The host serves every mode's routes from one listener
// by path prefix, keeps the old per-mode ports open when asked to, and stops
// everything in order on SIGTERM. A mode's own code does not change to run
// here: its routes, settings and service identities stay exactly as they
// were when it was a service of its own.
package modhost

import (
	"context"
	"net/http"
)

// Module is one driver mode, built and ready to serve.
type Module struct {
	// Name is the mode: "taxi", "dispatch" or "hauling".
	Name string

	// Handler is the mode's complete HTTP engine.
	Handler http.Handler

	// Routes lists every method and path the engine registered (gin's
	// route table). The host checks them against Owns at startup.
	Routes []Route

	// Workers run until ctx is cancelled.
	Workers []func(ctx context.Context) error

	// Close releases the mode's resources (pools, clients, queue servers).
	// It runs after the HTTP listeners have shut down and every worker has
	// returned.
	Close func()
}

// Route is one registered method and path.
type Route struct {
	Method string
	Path   string
}

// Builder builds a mode. Startup failures stop the process, as they did when
// each mode was its own service.
type Builder func(ctx context.Context) *Module
