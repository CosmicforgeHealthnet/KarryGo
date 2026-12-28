package modhost

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/gin-gonic/gin"
)

// DefaultAddr is driver-service's own port.
const DefaultAddr = ":8116"

// Config says what to run and where.
type Config struct {
	// Addr serves every mode (DRIVER_HTTP_ADDR).
	Addr string
	// Modes to build, in order (DRIVER_MODES; default all).
	Modes []string
	// Legacy keeps a mode's old port open, serving only that mode exactly
	// as its own service did (DRIVER_LEGACY_LISTENERS, e.g.
	// "taxi=:8102,dispatch=:8103,hauling=:8104"). Off unless set: callers
	// that still use the old ports can move one at a time.
	Legacy map[string]string
	// Context, when set, adds shared objects to the context every mode is
	// built with (the driver-account registry), so modes can find each other
	// in-process.
	Context func(context.Context) context.Context
	// Translate, when set, runs before a request on the combined listener
	// reaches its mode. Legacy listeners never translate: they serve their
	// mode exactly as its own service did.
	Translate Translator
	// AfterBuild, when set, runs once every mode is built (so each mode's
	// migrations have run) and before any worker starts or any request is
	// served. A failure stops startup.
	AfterBuild func(context.Context) error
}

// ConfigFromEnv reads the host settings.
func ConfigFromEnv(available []string) (Config, error) {
	cfg := Config{Addr: os.Getenv("DRIVER_HTTP_ADDR"), Legacy: map[string]string{}}
	if cfg.Addr == "" {
		cfg.Addr = DefaultAddr
	}
	known := map[string]bool{}
	for _, m := range available {
		known[m] = true
	}
	if raw := strings.TrimSpace(os.Getenv("DRIVER_MODES")); raw != "" {
		for _, m := range strings.Split(raw, ",") {
			m = strings.TrimSpace(m)
			if !known[m] {
				return cfg, fmt.Errorf("DRIVER_MODES: unknown mode %q (known: %s)", m, strings.Join(available, ", "))
			}
			cfg.Modes = append(cfg.Modes, m)
		}
	} else {
		cfg.Modes = append(cfg.Modes, available...)
	}
	if raw := strings.TrimSpace(os.Getenv("DRIVER_LEGACY_LISTENERS")); raw != "" {
		for _, pair := range strings.Split(raw, ",") {
			mode, addr, ok := strings.Cut(strings.TrimSpace(pair), "=")
			if !ok || !known[mode] || addr == "" {
				return cfg, fmt.Errorf("DRIVER_LEGACY_LISTENERS: %q is not mode=addr", pair)
			}
			cfg.Legacy[mode] = addr
		}
	}
	return cfg, nil
}

// Run builds the chosen modes and serves them until SIGINT/SIGTERM.
func Run(cfg Config, builders map[string]Builder) {
	if os.Getenv("APP_ENV") == "production" {
		gin.SetMode(gin.ReleaseMode)
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if cfg.Context != nil {
		ctx = cfg.Context(ctx)
	}

	var modules []*Module
	for _, name := range cfg.Modes {
		build := builders[name]
		if build == nil {
			log.Fatalf("driver-service: no builder for mode %q", name)
		}
		m := build(ctx)
		if m == nil || m.Handler == nil {
			log.Fatalf("driver-service: mode %q built nothing", name)
		}
		m.Name = name
		modules = append(modules, m)
		log.Printf("driver-service: %s ready (%d routes, %d workers)", name, len(m.Routes), len(m.Workers))
	}
	if err := CheckOwnership(modules); err != nil {
		log.Fatalf("driver-service: %v", err)
	}
	if cfg.AfterBuild != nil {
		if err := cfg.AfterBuild(ctx); err != nil {
			log.Fatalf("driver-service: %v", err)
		}
	}

	servers := []*http.Server{{Addr: cfg.Addr, Handler: NewRouter(modules).WithTranslator(cfg.Translate), ReadHeaderTimeout: 10 * time.Second}}
	for _, m := range modules {
		if addr := cfg.Legacy[m.Name]; addr != "" {
			servers = append(servers, &http.Server{Addr: addr, Handler: m.Handler, ReadHeaderTimeout: 10 * time.Second})
		}
	}

	var workers sync.WaitGroup
	for _, m := range modules {
		for _, worker := range m.Workers {
			if worker == nil {
				continue
			}
			workers.Add(1)
			go func(mode string, run func(context.Context) error) {
				defer workers.Done()
				if err := run(ctx); err != nil && !errors.Is(err, context.Canceled) {
					log.Printf("driver-service: %s worker stopped: %v", mode, err)
				}
			}(m.Name, worker)
		}
	}

	for _, s := range servers {
		go func(s *http.Server) {
			log.Printf("driver-service listening on %s", s.Addr)
			if err := s.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
				log.Fatalf("driver-service: listener %s stopped: %v", s.Addr, err)
			}
		}(s)
	}

	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, s := range servers {
		if err := s.Shutdown(shutdownCtx); err != nil {
			log.Printf("driver-service: shutdown %s: %v", s.Addr, err)
		}
	}
	workers.Wait()
	for i := len(modules) - 1; i >= 0; i-- {
		if modules[i].Close != nil {
			modules[i].Close()
		}
	}
}

// RunStandalone serves one mode exactly as its old service did: on
// HTTP_ADDR (or fallbackAddr) with its own /health and /ready. The per-mode
// commands use it, so each mode can still be deployed on its own.
func RunStandalone(name, fallbackAddr string, build Builder) {
	addr := os.Getenv("HTTP_ADDR")
	if addr == "" {
		addr = fallbackAddr
	}
	cfg := Config{Addr: addr, Modes: []string{name}}
	// The combined router would answer /health and /ready for the host; a
	// standalone mode answers them itself, so serve its handler directly.
	runSingle(cfg, name, build)
}

func runSingle(cfg Config, name string, build Builder) {
	if os.Getenv("APP_ENV") == "production" {
		gin.SetMode(gin.ReleaseMode)
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	m := build(ctx)
	if m == nil || m.Handler == nil {
		log.Fatalf("%s: built nothing", name)
	}
	server := &http.Server{Addr: cfg.Addr, Handler: m.Handler, ReadHeaderTimeout: 10 * time.Second}
	var workers sync.WaitGroup
	for _, worker := range m.Workers {
		if worker == nil {
			continue
		}
		workers.Add(1)
		go func(run func(context.Context) error) {
			defer workers.Done()
			if err := run(ctx); err != nil && !errors.Is(err, context.Canceled) {
				log.Printf("%s worker stopped: %v", name, err)
			}
		}(worker)
	}
	go func() {
		log.Printf("%s listening on %s", name, cfg.Addr)
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("%s stopped: %v", name, err)
		}
	}()
	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := server.Shutdown(shutdownCtx); err != nil {
		log.Printf("%s shutdown: %v", name, err)
	}
	workers.Wait()
	if m.Close != nil {
		m.Close()
	}
}

// GinRoutes lists a gin engine's routes for Module.Routes.
func GinRoutes(engine *gin.Engine) []Route {
	var out []Route
	for _, r := range engine.Routes() {
		out = append(out, Route{Method: r.Method, Path: r.Path})
	}
	return out
}
