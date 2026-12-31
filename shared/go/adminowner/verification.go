package adminowner

// VerificationProfile is the minimized verification-compliance-service owner
// contract (Section 18). Document references, identity numbers, bank data and
// reviewer free text are deliberately absent; automation output is exposed
// only as bounded finding codes. Verification remains the sole authority for
// formal status; HQ and Vendor only observe it.
func VerificationProfile() Profile {
	contract := "verification.admin-resources.v1"
	def := func(kind, capability string, dims, counters, refs []string) Definition {
		return Definition{Kind: kind, Capability: capability, SourceContract: contract, Dimensions: dims, Counters: counters, References: refs}
	}
	return Profile{Owner: "verification-compliance-service", Domain: "verification", Prefix: "VERIFICATION_COMPLIANCE", Path: "/internal/verification/v1/admin", Definitions: map[string]Definition{
		"vendor-cases":             def("vendor-cases", "verification.vendor_cases.read", []string{"dimension", "subject_type", "automation_recommendation", "expires_at", "reason_code"}, []string{"document_count", "finding_count", "appeal_count"}, []string{"business", "subject"}),
		"vendor-case-findings":     def("vendor-case-findings", "verification.findings.read", []string{"check_code", "outcome", "severity"}, []string{"case_version"}, []string{"case"}),
		"asset-capability-cases":   def("asset-capability-cases", "verification.asset_cases.read", []string{"authority", "capability_code", "product_code", "expires_at"}, []string{"policy_version"}, []string{"asset", "provider"}),
		"organization-submissions": def("organization-submissions", "verification.organization_submissions.read", []string{"restriction_status"}, nil, []string{"organization"}),
		// C6: provider and vehicle cases from dispatch, taxi and hauling, each
		// labelled with its origin. Document URLs are never projected; only
		// the document kind, content type and the opaque media object id.
		"provider-cases":          def("provider-cases", "verification.provider_cases.read", []string{"product", "source_service", "subject_type", "submission_ref", "reason_code", "decided_at"}, []string{"document_count"}, []string{"subject", "organization", "owner"}),
		"provider-case-documents": def("provider-case-documents", "verification.provider_case_documents.read", []string{"document_kind", "content_type"}, []string{"ordinal"}, []string{"case", "media_object"}),
		"provider-case-history":   def("provider-case-history", "verification.provider_case_history.read", []string{"decision", "reason_code"}, []string{"source_version"}, []string{"case"}),
		// The single HQ inbox across every case family, and the outcome feed
		// of every recorded decision, both carrying product, source service,
		// subject type and subject. Inbox rows also carry which vendor check
		// it is, how many documents came with the case, a vendor check's
		// business and the provider a vehicle belongs to.
		"verification-cases":    def("verification-cases", "verification.cases.read", []string{"case_kind", "product", "source_service", "subject_type", "reason_code", "dimension"}, []string{"document_count"}, []string{"case", "subject", "organization", "business", "owner"}),
		"verification-outcomes": def("verification-outcomes", "verification.outcomes.read", []string{"case_kind", "product", "source_service", "subject_type", "reason_code"}, []string{"source_version"}, []string{"case", "subject", "organization"}),
	}}
}
