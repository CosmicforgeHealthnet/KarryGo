package app

import (
	"context"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/serviceapp"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
)

// BuildInfo is the build identity GET /version reports.
type BuildInfo struct {
	Version     string
	Commit      string
	BuildTime   string
	Environment string
}

// ResolveBuildInfo prefers the BUILD_VERSION / BUILD_COMMIT / BUILD_TIME
// configuration and falls back to the linker-stamped
// shared/go/serviceapp build info (which itself falls back to
// BUILD_COMMIT_SHA and the Go VCS stamp, then "unknown").
func ResolveBuildInfo(cfg config.Config) BuildInfo {
	stamped := serviceapp.CurrentBuildInfo(config.ServiceName)
	info := BuildInfo{
		Version:     cfg.BuildVersion,
		Commit:      cfg.BuildCommit,
		BuildTime:   cfg.BuildTime,
		Environment: cfg.AppEnv,
	}
	if info.Version == "" {
		info.Version = stamped.Version
	}
	if info.Commit == "" {
		info.Commit = stamped.CommitSHA
	}
	if info.BuildTime == "" {
		info.BuildTime = stamped.BuildTime
	}
	if info.Environment == "" {
		info.Environment = stamped.Environment
	}
	return info
}

func orUnknown(v string) string {
	if v == "" {
		return "unknown"
	}
	return v
}

func version(opts Options) gin.HandlerFunc {
	return func(c *gin.Context) {
		schema := "unknown"
		if opts.SchemaVersion != nil {
			ctx, cancel := context.WithTimeout(c.Request.Context(), 2*time.Second)
			if v, err := opts.SchemaVersion(ctx); err == nil && v != "" {
				schema = v
			}
			cancel()
		}
		c.JSON(http.StatusOK, gin.H{
			"service":       config.ServiceName,
			"version":       orUnknown(opts.Build.Version),
			"commit":        orUnknown(opts.Build.Commit),
			"buildTime":     orUnknown(opts.Build.BuildTime),
			"environment":   orUnknown(opts.Build.Environment),
			"schemaVersion": schema,
		})
	}
}

type readyzCheck struct {
	Dependency string `json:"dependency"`
	Status     string `json:"status"`
	Critical   bool   `json:"critical"`
}

// readyz evaluates every readiness check. Any critical failure answers 503
// "not_ready"; only non-critical failures answer 200 "degraded"; none answers
// 200 "ready". Failures are reported by name only -- never an error string,
// URL or credential.
func readyz(opts Options) gin.HandlerFunc {
	return func(c *gin.Context) {
		checks := make([]readyzCheck, 0, len(opts.ReadyChecks)+1)
		criticalFailed, degraded := false, false
		for _, check := range opts.ReadyChecks {
			checkCtx, cancel := context.WithTimeout(c.Request.Context(), 2*time.Second)
			err := check.Check(checkCtx)
			cancel()
			entry := readyzCheck{Dependency: check.Name, Status: "ok", Critical: !check.NonCritical}
			if err != nil {
				entry.Status = "unavailable"
				if check.NonCritical {
					degraded = true
				} else {
					criticalFailed = true
				}
			}
			checks = append(checks, entry)
		}
		if opts.WorkerReady != nil {
			// The in-process worker loop is not needed to serve the API, so
			// a not-ready worker degrades rather than fails readiness here.
			entry := readyzCheck{Dependency: "worker", Status: "ok"}
			if !opts.WorkerReady() {
				entry.Status = "not_ready"
				degraded = true
			}
			checks = append(checks, entry)
		}
		status, code := "ready", http.StatusOK
		switch {
		case criticalFailed:
			status, code = "not_ready", http.StatusServiceUnavailable
		case degraded:
			status = "degraded"
		}
		c.JSON(code, gin.H{"service": config.ServiceName, "status": status, "checks": checks})
	}
}
