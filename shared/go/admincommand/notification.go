package admincommand

// NotificationSpec is notification-service's closed command dictionary.
// Templates are addressed through the template catalogue subject with the
// template's "key:locale" as the case, fenced on the template's own
// administrative version (0 creates it); every upsert records a new immutable
// content version. RESEND_MESSAGE re-arms a message's failed deliveries
// through Notification's own retry pipeline; it never composes new content.
func NotificationSpec() Spec {
	catalogue := kinds("template-catalogues")
	return Spec{Owner: "notification-service", Domain: "notification", Contract: "notification.admin-command.v1", Capability: "notification.admin.command.execute", ReadCapability: "notification.admin.command.read", ApproveCapability: "notification.admin.command.approve", Actions: map[string]ActionSpec{
		"UPSERT_TEMPLATE":  {SubjectKinds: catalogue, RequiresCase: true, VersionOf: VersionCase, Params: map[string]ParamSpec{"title": {Kind: ParamText, Max: 200, Required: true}, "body": {Kind: ParamTextBlock, Max: 4000, Required: true}, "channels": {Kind: ParamText, Max: 64}}},
		"DISABLE_TEMPLATE": {SubjectKinds: catalogue, RequiresCase: true, VersionOf: VersionCase},
		"ENABLE_TEMPLATE":  {SubjectKinds: catalogue, RequiresCase: true, VersionOf: VersionCase},
		"RESEND_MESSAGE":   {SubjectKinds: kinds("messages"), VersionOf: VersionSubject},
	}}
}
