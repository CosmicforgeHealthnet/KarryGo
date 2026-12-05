package adminowner

// NotificationProfile is the minimized notification-service owner contract.
// Message titles, bodies, template data, recipient email/phone, provider
// error text and device tokens never cross it; a device is identified by a
// token fingerprint and a template by its key, locale and content digest.
// Campaign revisions keep their own HQ campaign readback contract.
func NotificationProfile() Profile {
	contract := "notification.admin-resources.v1"
	def := func(kind, capability string, dims, counters, refs []string) Definition {
		return Definition{Kind: kind, Capability: capability, SourceContract: contract, Dimensions: dims, Counters: counters, References: refs}
	}
	return Profile{Owner: "notification-service", Domain: "notification", Prefix: "NOTIFICATION", Path: "/internal/notification/v1/admin", Definitions: map[string]Definition{
		"messages":            def("messages", "notification.messages.read", []string{"source_service", "event_type", "recipient_type", "template_key", "locale", "priority"}, []string{"channel_count", "delivery_count", "failed_delivery_count"}, []string{"recipient", "template"}),
		"deliveries":          def("deliveries", "notification.deliveries.read", []string{"channel", "provider", "next_attempt_at"}, []string{"attempts"}, []string{"message"}),
		"template-catalogues": def("template-catalogues", "notification.templates.read", nil, []string{"templates_total", "templates_active"}, nil),
		"templates":           def("templates", "notification.templates.read", []string{"template_key", "locale", "channels", "content_sha256"}, []string{"content_version"}, []string{"template_catalogue"}),
		"devices":             def("devices", "notification.devices.read", []string{"recipient_type", "platform", "app", "token_fingerprint"}, nil, []string{"recipient"}),
	}}
}
