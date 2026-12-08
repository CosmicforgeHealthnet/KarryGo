package admincommand

// PartnerSpec is partner-web-service's closed command dictionary (KG4).
// Suspension blocks the partner's API keys and dashboard sessions;
// reinstatement restores the status the account had before. Revoking a key
// is final: the partner issues a new key themselves, so no secret is ever
// created or returned through the Bridge (there is no rotate action).
func PartnerSpec() Spec {
	return Spec{Owner: "partner-web-service", Domain: "partner", Contract: "partner.admin-command.v1", Capability: "partner.admin.command.execute", ReadCapability: "partner.admin.command.read", ApproveCapability: "partner.admin.command.approve", Actions: map[string]ActionSpec{
		"SUSPEND_PARTNER":    {SubjectKinds: kinds("accounts"), RequiresApproval: true, VersionOf: VersionSubject, Params: map[string]ParamSpec{"reason": enum(true, "FRAUD_SIGNAL", "ABUSE", "NON_PAYMENT", "SECURITY_INCIDENT", "CONTRACT_BREACH", "REGULATORY_ORDER")}},
		"REINSTATE_PARTNER":  {SubjectKinds: kinds("accounts"), RequiresApproval: true, VersionOf: VersionSubject},
		"REVOKE_PARTNER_KEY": {SubjectKinds: kinds("api-keys"), RequiresApproval: true, VersionOf: VersionSubject, Params: map[string]ParamSpec{"reason": enum(true, "KEY_COMPROMISED", "ABUSE", "PARTNER_REQUEST", "SECURITY_INCIDENT")}},
	}}
}
