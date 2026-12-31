package verificationintake

import (
	"encoding/json"
	"strings"
	"unicode/utf8"
)

// ApplicantField is one line of what a reviewer needs to recognise who a case
// is about ("Name", "Phone", "Plate number", ...). The owning service decides
// the lines; HQ shows them as given. They are a snapshot taken when the case
// is submitted, so the reviewer sees what was submitted.
type ApplicantField struct {
	Label string `json:"label"`
	Value string `json:"value"`
}

// ApplicantMediaType is how a case's applicant details are served to HQ
// through the record content channel ("<case>:applicant").
const ApplicantMediaType = "application/vnd.cosmicforge.applicant+json"

// ApplicantDocument names the applicant details of a case on the content
// channel.
const ApplicantDocument = "applicant"

const (
	maxApplicantFields = 24
	maxApplicantLabel  = 60
	maxApplicantValue  = 300
)

// CleanApplicant trims every line, drops empty ones and caps the list, so an
// owner can build it straight from optional columns.
func CleanApplicant(fields []ApplicantField) []ApplicantField {
	out := make([]ApplicantField, 0, len(fields))
	for _, f := range fields {
		label, value := clip(f.Label, maxApplicantLabel), clip(f.Value, maxApplicantValue)
		if label == "" || value == "" {
			continue
		}
		out = append(out, ApplicantField{Label: label, Value: value})
		if len(out) == maxApplicantFields {
			break
		}
	}
	return out
}

// ApplicantJSON is the stored form of a cleaned list ("[]" when empty).
func ApplicantJSON(fields []ApplicantField) []byte {
	raw, _ := json.Marshal(CleanApplicant(fields))
	return raw
}

func clip(s string, max int) string {
	s = strings.Join(strings.Fields(s), " ")
	for len(s) > max {
		_, size := utf8.DecodeLastRuneInString(s)
		s = s[:len(s)-size]
	}
	return strings.TrimSpace(s)
}

// ApplicantSQL builds the applicant column of a Sweeper query from label and
// SQL expression pairs: ApplicantSQL("Name", "p.full_name", "Phone", "p.phone").
// Labels are fixed by the owner; NULL or empty values are dropped later.
func ApplicantSQL(pairs ...string) string {
	parts := make([]string, 0, len(pairs)/2)
	for i := 0; i+1 < len(pairs); i += 2 {
		parts = append(parts, "jsonb_build_object('label','"+strings.ReplaceAll(pairs[i], "'", "''")+"','value',("+pairs[i+1]+")::text)")
	}
	return "jsonb_build_array(" + strings.Join(parts, ",") + ")"
}
