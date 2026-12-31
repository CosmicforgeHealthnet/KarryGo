package verificationintake

import (
	"strings"
	"testing"
)

func TestCleanApplicantDropsEmptyAndCaps(t *testing.T) {
	in := []ApplicantField{
		{Label: "Name", Value: "  James   Ariel "},
		{Label: "Engine", Value: ""},
		{Label: "", Value: "orphan"},
		{Label: "Phone", Value: strings.Repeat("9", 400)},
	}
	out := CleanApplicant(in)
	if len(out) != 2 || out[0] != (ApplicantField{Label: "Name", Value: "James Ariel"}) || len(out[1].Value) != maxApplicantValue {
		t.Fatalf("clean = %#v", out)
	}
	many := make([]ApplicantField, 40)
	for i := range many {
		many[i] = ApplicantField{Label: "L", Value: "v"}
	}
	if got := len(CleanApplicant(many)); got != maxApplicantFields {
		t.Fatalf("fields = %d, want %d", got, maxApplicantFields)
	}
	if string(ApplicantJSON(nil)) != "[]" {
		t.Fatalf("empty json = %s", ApplicantJSON(nil))
	}
}

func TestApplicantSQLQuotesLabels(t *testing.T) {
	got := ApplicantSQL("Driver's licence", "p.licence", "Phone", "p.phone")
	want := "jsonb_build_array(jsonb_build_object('label','Driver''s licence','value',(p.licence)::text),jsonb_build_object('label','Phone','value',(p.phone)::text))"
	if got != want {
		t.Fatalf("sql = %s", got)
	}
}

func TestApplicantIsNotFingerprinted(t *testing.T) {
	req := IntakeRequest{Product: Product, SourceService: SourceTaxi, SubjectType: SubjectTaxiDriver, SubjectID: "d1", SubmissionRef: "s1"}
	with := req
	with.Applicant = []ApplicantField{{Label: "Name", Value: "A"}}
	if req.Fingerprint() != with.Fingerprint() {
		t.Fatal("applicant details must not change the fingerprint")
	}
}
