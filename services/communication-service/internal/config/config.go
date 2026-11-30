// Package config loads communication-service settings from the environment.
//
// Nothing security-relevant has a default: without caller secrets no service
// can deliver events or ask for sessions, and without a CF Meet credential the
// service refuses to start.
package config

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// Config is the full service configuration.
type Config struct {
	AppEnv      string
	HTTPAddr    string
	Migration   bool
	DatabaseURL string

	// ServiceSecrets are the HMAC secrets of every service allowed to call
	// the internal routes ("caller=secret,...").
	ServiceSecrets serviceauth.Secrets

	// CFMeetBaseURL is the CF Meet API gateway origin; CFMeetCredential the
	// cfmk_ platform credential of Karryam's CF Meet environment.
	CFMeetBaseURL    string
	CFMeetCredential string

	// ViewDays: participants can read a finished conversation this long.
	// KeepDays: CF Meet keeps it this long, then it is deleted unless held.
	ViewDays int
	KeepDays int

	SessionTTL time.Duration

	SyncInterval      time.Duration
	RetentionInterval time.Duration
	BatchSize         int
}

// Load reads the environment.
func Load() Config {
	return Config{
		AppEnv:            getEnv("COMMUNICATION_APP_ENV", "development"),
		HTTPAddr:          getEnv("COMMUNICATION_HTTP_ADDR", ":8095"),
		Migration:         getEnvBool("COMMUNICATION_MIGRATION", false),
		DatabaseURL:       os.Getenv("COMMUNICATION_DATABASE_URL"),
		ServiceSecrets:    serviceauth.ParseSecrets(os.Getenv("COMMUNICATION_SERVICE_SECRETS")),
		CFMeetBaseURL:     getEnv("COMMUNICATION_CFMEET_BASE_URL", "https://api.cfmeet.com"),
		CFMeetCredential:  strings.TrimSpace(os.Getenv("COMMUNICATION_CFMEET_CREDENTIAL")),
		ViewDays:          getEnvInt("COMMUNICATION_VIEW_DAYS", 30),
		KeepDays:          getEnvInt("COMMUNICATION_KEEP_DAYS", 90),
		SessionTTL:        time.Duration(getEnvInt("COMMUNICATION_SESSION_TTL_SECONDS", 3600)) * time.Second,
		SyncInterval:      time.Duration(getEnvInt("COMMUNICATION_SYNC_INTERVAL_SECONDS", 2)) * time.Second,
		RetentionInterval: time.Duration(getEnvInt("COMMUNICATION_RETENTION_INTERVAL_SECONDS", 900)) * time.Second,
		BatchSize:         getEnvInt("COMMUNICATION_BATCH_SIZE", 50),
	}
}

// Validate reports every problem at once.
func (c Config) Validate() error {
	var problems []string
	if strings.TrimSpace(c.DatabaseURL) == "" {
		problems = append(problems, "COMMUNICATION_DATABASE_URL is required")
	}
	if !strings.HasPrefix(c.CFMeetCredential, "cfmk_") {
		problems = append(problems, "COMMUNICATION_CFMEET_CREDENTIAL must be a cfmk_ CF Meet platform credential")
	}
	if c.AppEnv == "production" && strings.HasPrefix(c.CFMeetCredential, "cfmk_sbx_") {
		problems = append(problems, "production must not use a CF Meet sandbox credential")
	}
	if !strings.HasPrefix(c.CFMeetBaseURL, "https://") {
		problems = append(problems, "COMMUNICATION_CFMEET_BASE_URL must be an https origin")
	}
	if c.ViewDays < 1 || c.KeepDays < c.ViewDays || c.KeepDays > 3650 {
		problems = append(problems, "COMMUNICATION_VIEW_DAYS must be at least 1 and COMMUNICATION_KEEP_DAYS at least as long (at most 3650)")
	}
	if c.SessionTTL < time.Minute || c.SessionTTL > 24*time.Hour {
		problems = append(problems, "COMMUNICATION_SESSION_TTL_SECONDS must be between 60 and 86400")
	}
	if c.SyncInterval < time.Second || c.RetentionInterval < time.Minute {
		problems = append(problems, "COMMUNICATION_SYNC_INTERVAL_SECONDS must be at least 1 and COMMUNICATION_RETENTION_INTERVAL_SECONDS at least 60")
	}
	if c.BatchSize < 1 || c.BatchSize > 500 {
		problems = append(problems, "COMMUNICATION_BATCH_SIZE must be between 1 and 500")
	}
	if len(problems) > 0 {
		return fmt.Errorf("invalid configuration: %s", strings.Join(problems, "; "))
	}
	return nil
}

func getEnv(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func getEnvInt(key string, fallback int) int {
	v := strings.TrimSpace(os.Getenv(key))
	if v == "" {
		return fallback
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		// A typo must stop startup, not silently become the default.
		return invalidInt
	}
	return n
}

const invalidInt = -1 << 31

func getEnvBool(key string, fallback bool) bool {
	v := strings.TrimSpace(os.Getenv(key))
	if v == "" {
		return fallback
	}
	b, err := strconv.ParseBool(v)
	if err != nil {
		return fallback
	}
	return b
}
