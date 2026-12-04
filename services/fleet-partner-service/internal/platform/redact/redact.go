// Package redact is the single, centralized sensitive-key detector every
// logging and audit-summary path in this service must go through.
//
// Before this package existed, internal/observability/logging.go and
// internal/platform/audit.go each kept their own hand-maintained key list —
// observability's used an exact (non-substring) map lookup, so a caller
// logging a field named "access_token" or "apiKey" was never redacted even
// though "token"/"api_key" both being sensitive was the evident intent. One
// list, matched consistently, closes that drift permanently rather than
// requiring the next new sensitive-field name to be added correctly in two
// places at once.
package redact

import (
	"regexp"
	"strings"
)

// SensitiveKeySubstrings are matched case-insensitively as substrings of a
// field name (so "access_token", "refreshToken" and "Authorization-Header"
// all match), per Section 28's requirement to support common naming
// variants rather than exact key names only.
var SensitiveKeySubstrings = []string{
	"password", "passcode", "token", "authorization", "cookie", "secret",
	"api_key", "apikey", "otp", "mfa", "nin", "bvn", "bank",
	"account_number", "card", "cvv", "signed_url", "signedurl",
	"passport", "ssn", "document",
}

// IsSensitiveKey reports whether key should never appear unredacted in a log
// line, audit summary or error message.
func IsSensitiveKey(key string) bool {
	lower := strings.ToLower(key)
	for _, needle := range SensitiveKeySubstrings {
		if strings.Contains(lower, needle) {
			return true
		}
	}
	return false
}

// Free-text shapes Text scrubs (Section 66 SEC-004): URL userinfo, bearer
// tokens, bare JWTs, key=value / key: value secrets and one-time codes, and
// long digit runs (national ids, BVN/NIN, account and phone numbers), which
// are cut to their last four digits.
var (
	textURLUserinfo = regexp.MustCompile(`([a-zA-Z][a-zA-Z0-9+.-]*://)[^/\s:@]+:[^/\s@]+@`)
	textBearer      = regexp.MustCompile(`(?i)\bbearer\s+[A-Za-z0-9._~+/=-]+`)
	textJWT         = regexp.MustCompile(`\beyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*`)
	textKeyValue    = regexp.MustCompile(`(?i)\b([A-Za-z_-]*?(?:password|passwd|pwd|passcode|secret|token|api[_-]?key|access[_-]?key|authorization|signature|otp|code|cookie|pin))("?\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s,;&}]+)`)
	textLongDigits  = regexp.MustCompile(`\b\d{6,}(\d{4})\b`)
)

// MaxTextLength bounds every scrubbed message.
const MaxTextLength = 300

// Text scrubs credentials, one-time codes and full identifiers from free
// text (an error message, a downstream response summary) and bounds its
// length, so the result is safe to log or store.
func Text(message string) string {
	message = textURLUserinfo.ReplaceAllString(message, "${1}[REDACTED]@")
	message = textBearer.ReplaceAllString(message, "Bearer [REDACTED]")
	message = textJWT.ReplaceAllString(message, "[REDACTED_JWT]")
	message = textKeyValue.ReplaceAllString(message, "${1}${2}[REDACTED]")
	message = textLongDigits.ReplaceAllString(message, "***${1}")
	if len(message) > MaxTextLength {
		message = message[:MaxTextLength]
	}
	return message
}
