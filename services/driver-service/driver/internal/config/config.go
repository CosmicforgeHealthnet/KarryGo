// Package config reads the driver account's settings (DRIVER_*).
package config

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

// Development defaults. Validate refuses every one of them in production.
const (
	devAccessSecret  = "development-driver-access-token-secret"
	devRefreshSecret = "development-driver-refresh-token-secret"
	devOTPSecret     = "development-driver-otp-secret"
)

// DefaultDatabaseURL is the local single database (driver-local-bootstrap.sh),
// in the driver schema.
const DefaultDatabaseURL = "postgres://cosmicforge_logistics:cosmicforge_logistics@localhost:5452/driver_service?sslmode=disable&options=-c%20search_path%3Ddriver%2Cpublic"

type Config struct {
	AppEnv        string
	DatabaseURL   string
	Migration     bool
	MigrationsDir string

	AccessTokenSecret  []byte
	RefreshTokenSecret []byte
	OTPSecret          []byte
	AccessTokenTTL     time.Duration
	RefreshTokenTTL    time.Duration

	OTPTTL         time.Duration
	OTPMaxAttempts int
	OTPRateWindow  time.Duration
	OTPMaxRequests int
	// OTPDebug returns sign-in codes in the API response (local dev only).
	OTPDebug bool

	TestLoginPhones string
	TestLoginCode   string

	// Email sign-in codes go through notification-service.
	NotificationURL    string
	NotificationSecret []byte

	// LinkBackfill links every existing mode account once at start-up
	// (idempotent; leave on only for the run that should do it).
	LinkBackfill bool

	// Link events (identity.driver.linked.v1) are relayed here when set.
	EventsURL    string
	EventsPath   string
	EventsSecret []byte
}

func Load() Config {
	return Config{
		AppEnv:        firstNonEmpty(os.Getenv("DRIVER_APP_ENV"), os.Getenv("APP_ENV"), "development"),
		DatabaseURL:   getEnv("DRIVER_DATABASE_URL", DefaultDatabaseURL),
		Migration:     getEnvBool("DRIVER_MIGRATION", false),
		MigrationsDir: getEnv("DRIVER_MIGRATIONS_DIR", "driver/migrations"),

		AccessTokenSecret:  []byte(getEnv("DRIVER_ACCESS_TOKEN_SECRET", devAccessSecret)),
		RefreshTokenSecret: []byte(getEnv("DRIVER_REFRESH_TOKEN_SECRET", devRefreshSecret)),
		OTPSecret:          []byte(getEnv("DRIVER_OTP_SECRET", devOTPSecret)),
		AccessTokenTTL:     seconds("DRIVER_ACCESS_TOKEN_TTL_SECONDS", 900),
		RefreshTokenTTL:    seconds("DRIVER_REFRESH_TOKEN_TTL_SECONDS", 30*24*3600),

		OTPTTL:         seconds("DRIVER_OTP_TTL_SECONDS", 300),
		OTPMaxAttempts: getEnvInt("DRIVER_OTP_MAX_ATTEMPTS", 5),
		OTPRateWindow:  seconds("DRIVER_OTP_RATE_WINDOW_SECONDS", 600),
		OTPMaxRequests: getEnvInt("DRIVER_OTP_MAX_REQUESTS", 5),
		OTPDebug:       getEnvBool("DRIVER_OTP_DEBUG", false),

		TestLoginPhones: os.Getenv("DRIVER_TEST_LOGIN_PHONES"),
		TestLoginCode:   os.Getenv("DRIVER_TEST_LOGIN_CODE"),

		NotificationURL:    strings.TrimSpace(os.Getenv("DRIVER_NOTIFICATION_URL")),
		NotificationSecret: []byte(os.Getenv("DRIVER_NOTIFICATION_SECRET")),

		LinkBackfill: getEnvBool("DRIVER_LINK_BACKFILL", false),

		EventsURL:    strings.TrimSpace(os.Getenv("DRIVER_EVENTS_URL")),
		EventsPath:   getEnv("DRIVER_EVENTS_PATH", "/internal/driver-events/v1/events"),
		EventsSecret: []byte(os.Getenv("DRIVER_EVENTS_SECRET")),
	}
}

// IsProduction reports whether this is a production deployment.
func (c Config) IsProduction() bool {
	return strings.EqualFold(strings.TrimSpace(c.AppEnv), "production")
}

// Validate refuses settings that are unsafe or cannot work.
func (c Config) Validate() error {
	var problems []string
	if c.AccessTokenTTL <= 0 || c.RefreshTokenTTL <= 0 || c.OTPTTL <= 0 || c.OTPRateWindow <= 0 {
		problems = append(problems, "token and code lifetimes must be positive")
	}
	if c.OTPMaxAttempts <= 0 || c.OTPMaxRequests <= 0 {
		problems = append(problems, "DRIVER_OTP_MAX_ATTEMPTS and DRIVER_OTP_MAX_REQUESTS must be positive")
	}
	if c.IsProduction() {
		for name, value := range map[string]string{
			"DRIVER_ACCESS_TOKEN_SECRET":  string(c.AccessTokenSecret),
			"DRIVER_REFRESH_TOKEN_SECRET": string(c.RefreshTokenSecret),
			"DRIVER_OTP_SECRET":           string(c.OTPSecret),
		} {
			if strings.HasPrefix(value, "development-") || len(value) < 32 {
				problems = append(problems, name+" must be set to a strong secret (32+ characters) in production")
			}
		}
		if c.OTPDebug {
			problems = append(problems, "DRIVER_OTP_DEBUG must be off in production")
		}
	}
	if string(c.AccessTokenSecret) == string(c.RefreshTokenSecret) {
		problems = append(problems, "DRIVER_ACCESS_TOKEN_SECRET and DRIVER_REFRESH_TOKEN_SECRET must differ")
	}
	if (c.EventsURL == "") != (len(c.EventsSecret) == 0) {
		problems = append(problems, "DRIVER_EVENTS_URL and DRIVER_EVENTS_SECRET must be set together")
	}
	if len(problems) > 0 {
		return fmt.Errorf("driver settings: %s", strings.Join(problems, "; "))
	}
	return nil
}

func seconds(key string, fallback int) time.Duration {
	return time.Duration(getEnvInt(key, fallback)) * time.Second
}

func getEnv(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

func getEnvBool(key string, fallback bool) bool {
	value := strings.TrimSpace(os.Getenv(key))
	if value == "" {
		return fallback
	}
	parsed, err := strconv.ParseBool(value)
	if err != nil {
		return fallback
	}
	return parsed
}

func getEnvInt(key string, fallback int) int {
	value := strings.TrimSpace(os.Getenv(key))
	if value == "" {
		return fallback
	}
	parsed, err := strconv.Atoi(value)
	if err != nil {
		return fallback
	}
	return parsed
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}
