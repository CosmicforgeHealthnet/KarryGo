package adminowner

// Profiles is the finite owner contract dictionary, shared by typed callers
// and source adapters. It contains no origin, credential, policy value or grant.
type Profile struct {
	Owner, Domain, Prefix, Path string
	Definitions                 map[string]Definition
}

func Profiles() []Profile {
	providerDimensions := []string{"account", "onboarding", "identity_verification", "vehicle_verification", "document_compliance", "eligibility", "availability", "license_expiry"}
	assetDimensions := []string{"verification", "document_compliance", "eligibility", "license_expiry", "inspection"}
	missionDimensions := []string{"mode", "source_context", "execution", "custody", "handover", "return"}
	makeDef := func(domain, kind, capability string, dimensions, counters, references []string) Definition {
		return Definition{Kind: kind, Capability: capability, SourceContract: domain + ".admin-resources.v1", Dimensions: append([]string{}, dimensions...), Counters: append([]string{}, counters...), References: append([]string{}, references...)}
	}
	profiles := []Profile{
		{Owner: "customer-service", Domain: "customer", Prefix: "CUSTOMER", Path: "/internal/customer/v1/admin", Definitions: map[string]Definition{
			"review-work-items":  makeDef("customer", "review-work-items", "customer.review.work_item.state.read", nil, nil, []string{"customer"}),
			"review-states":      makeDef("customer", "review-states", "customer.review.read", nil, nil, nil),
			"customers":          makeDef("customer", "customers", "customer.directory.read", []string{"onboarding", "verification", "analytics_consent", "marketing_consent"}, nil, nil),
			"consents":           makeDef("customer", "consents", "customer.consent.read", []string{"active", "trip_sharing_enabled", "emergency_alerts_enabled"}, nil, []string{"customer"}),
			"booking-references": makeDef("customer", "booking-references", "customer.references.read", []string{"authority", "product", "movement_type"}, nil, []string{"customer", "booking", "mission"}),
		}},
		{Owner: "driver-taxi-service", Domain: "taxi", Prefix: "TAXI", Path: "/internal/taxi/v1/admin", Definitions: map[string]Definition{
			"recoveries":        makeDef("taxi", "recoveries", "taxi.recovery.read", []string{"subject_type", "trigger", "custody_transfer_required"}, nil, []string{"booking", "goods_mission", "original_provider", "original_vehicle", "replacement_provider", "replacement_vehicle"}),
			"providers":         makeDef("taxi", "providers", "taxi.providers.read", providerDimensions, nil, nil),
			"vehicles":          makeDef("taxi", "vehicles", "taxi.vehicles.read", assetDimensions, []string{"capacity_kg", "seat_capacity"}, []string{"provider"}),
			"independent-rides": makeDef("taxi", "independent-rides", "taxi.independent_rides.read", missionDimensions, nil, []string{"provider", "vehicle"}),
			// Corporate rides: the same native taxi_bookings rows, with the
			// organization the row itself records.
			"corporate-rides": makeDef("taxi", "corporate-rides", "taxi.corporate_rides.read", missionDimensions, nil, []string{"provider", "vehicle"}),
			// Vendor commerce goods missions. No geography or tenant is recorded
			// on the row; every dimension needs an owner-signed context.
			"goods-missions": makeDef("taxi", "goods-missions", "taxi.goods_missions.read", []string{"execution", "plan_binding", "custody"}, nil, []string{"provider", "vehicle"}),
			"incidents":      makeDef("taxi", "incidents", "taxi.incidents.read", []string{"subject_type", "category", "severity"}, nil, []string{"provider", "vehicle", "booking"}),
			// HQ-approved cancellation requests and the outcome of executing
			// each one through Taxi's own cancel path.
			"booking-cancellations": makeDef("taxi", "booking-cancellations", "taxi.booking_cancellations.read", []string{"subject_kind", "reason_code", "outcome"}, []string{"attempts"}, []string{"booking"}),
		}},
		{Owner: "driver-dispatch-delivery-service", Domain: "dispatch", Prefix: "DISPATCH", Path: "/internal/dispatch/v1/admin", Definitions: map[string]Definition{
			"incident-recovery-status": makeDef("dispatch", "incident-recovery-status", "dispatch.incident_recovery.read", []string{"recovery_result", "replacement_strategy", "next_attempt_at_utc", "deadline_utc"}, []string{"recovery_attempts", "captured_trip_revision"}, []string{"trip", "original_provider", "replacement_provider"}),
			"return-execution-status":  makeDef("dispatch", "return-execution-status", "dispatch.return_execution.read", []string{"assignment_state", "next_attempt_at_utc"}, []string{"assignment_attempts"}, []string{"trip", "recovery_action", "return_mission", "return_booking"}),
			"handover-states":          makeDef("dispatch", "handover-states", "dispatch.handover.read", []string{"stage", "notification"}, nil, []string{"trip"}),
			"incidents":                makeDef("dispatch", "incidents", "dispatch.incidents.read", []string{"reason", "replacement_strategy", "recovery_result"}, []string{"recovery_attempts"}, []string{"trip", "original_provider", "replacement_provider"}),
			"delivery-recoveries":      makeDef("dispatch", "delivery-recoveries", "dispatch.recovery.read", []string{"action"}, nil, []string{"trip", "delivery_attempt"}),
			"returns":                  makeDef("dispatch", "returns", "dispatch.returns.read", nil, nil, []string{"trip", "recovery_action", "return_mission", "return_booking"}),
			"riders":                   makeDef("dispatch", "riders", "dispatch.riders.read", providerDimensions, nil, nil),
			"motorcycles":              makeDef("dispatch", "motorcycles", "dispatch.motorcycles.read", assetDimensions, []string{"capacity_kg"}, []string{"provider"}),
			"missions":                 makeDef("dispatch", "missions", "dispatch.missions.read", missionDimensions, nil, []string{"provider", "vehicle", "fleet_assignment", "fleet_response"}),
			// Customer bookings (including unmatched ones that never get a trip),
			// assignment-queue delivery missions and Vendor commerce missions.
			"bookings":          makeDef("dispatch", "bookings", "dispatch.bookings.read", []string{"execution", "service_tier", "package_size"}, nil, []string{"provider"}),
			"delivery-missions": makeDef("dispatch", "delivery-missions", "dispatch.delivery_missions.read", []string{"execution", "source_type"}, nil, []string{"booking", "trip"}),
			"commerce-missions": makeDef("dispatch", "commerce-missions", "dispatch.commerce_missions.read", []string{"decision", "runtime"}, nil, []string{"booking", "trip"}),
			// Partner-API requests: Dispatch's own broadcast row for a request
			// that has no dispatch_bookings row.
			"partner-requests": makeDef("dispatch", "partner-requests", "dispatch.partner_requests.read", []string{"execution", "service_type"}, nil, []string{"provider"}),
			"custody-missions": makeDef("dispatch", "custody-missions", "dispatch.custody.read", []string{"phase", "handover", "return"}, nil, []string{"mission"}),
			// Rider onboarding verification steps, document metadata (never the
			// file location) and availability, read straight from Dispatch.
			"rider-verification-steps": makeDef("dispatch", "rider-verification-steps", "dispatch.rider_verification.read", []string{"step", "optional", "auto_confirmed", "confirm_method"}, nil, []string{"provider"}),
			"rider-documents":          makeDef("dispatch", "rider-documents", "dispatch.rider_documents.read", []string{"document_type", "mime_type"}, []string{"file_size"}, []string{"provider", "verification_step"}),
			"rider-availability":       makeDef("dispatch", "rider-availability", "dispatch.rider_availability.read", []string{"verified_to_go_online", "session_start"}, nil, []string{"provider"}),
			"booking-cancellations":    makeDef("dispatch", "booking-cancellations", "dispatch.booking_cancellations.read", []string{"subject_kind", "reason_code", "outcome"}, []string{"attempts"}, []string{"booking"}),
		}},
		{Owner: "driver-hauling-service", Domain: "hauling", Prefix: "HAULING", Path: "/internal/hauling/v1/admin", Definitions: map[string]Definition{
			"booking-cargo-inputs":  makeDef("hauling", "booking-cargo-inputs", "hauling.cargo_inputs.read", []string{"preferred_truck_type", "fragile_handling_required"}, []string{"recorded_weight_kg", "normalized_weight_grams"}, nil),
			"product-eligibility":   makeDef("hauling", "product-eligibility", "hauling.product_eligibility.read", []string{"product", "policy_revision", "effective_window", "effective_at_utc", "expires_at_utc", "record_window_usable", "inspection_reference_recorded", "certification_reference_recorded"}, []string{"authority_source_revision"}, []string{"provider", "truck"}),
			"fit-decisions":         makeDef("hauling", "fit-decisions", "hauling.fit_decisions.read", []string{"shadow", "policy_revision"}, []string{"captured_capability_revision"}, []string{"booking", "provider", "truck", "mission"}),
			"restrictions":          makeDef("hauling", "restrictions", "hauling.restrictions.read", []string{"subject_type", "reason"}, []string{"source_revision"}, []string{"subject"}),
			"custody-missions":      makeDef("hauling", "custody-missions", "hauling.custody.read", []string{"phase", "handover", "return"}, nil, []string{"mission"}),
			"providers":             makeDef("hauling", "providers", "hauling.providers.read", providerDimensions, nil, nil),
			"trucks":                makeDef("hauling", "trucks", "hauling.trucks.read", append(append([]string{}, assetDimensions...), []string{"enclosed", "weather_protected", "upright_safe", "fragile_safe", "refrigerated", "tail_lift", "crane", "hydraulic", "loading_ramp", "trailer_capable", "insurance_valid"}...), []string{"capacity_kg", "max_payload_grams", "internal_length_mm", "internal_width_mm", "internal_height_mm", "usable_volume_ml", "opening_width_mm", "opening_height_mm", "axle_count", "capability_version", "capability_source_version"}, []string{"provider"}),
			"recoveries":            makeDef("hauling", "recoveries", "hauling.recovery.read", []string{"trigger", "custody_transfer_required"}, nil, []string{"booking", "mission", "original_provider", "original_truck", "replacement_provider", "replacement_truck"}),
			"missions":              makeDef("hauling", "missions", "hauling.missions.read", missionDimensions, []string{"cargo_weight_kg"}, []string{"provider", "vehicle", "fleet_assignment", "fleet_response"}),
			"booking-cancellations": makeDef("hauling", "booking-cancellations", "hauling.booking_cancellations.read", []string{"subject_kind", "reason_code", "outcome"}, []string{"attempts"}, []string{"booking"}),
			"inspections":           {Kind: "inspections", Capability: "hauling.inspections.read", SourceContract: "hauling.admin-inspection.v1", Dimensions: []string{"inspection_kind", "conclusion", "performed_on", "valid_until"}, Counters: []string{"evidence_count"}, References: []string{"truck", "provider"}},
		}},
		{Owner: "fleet-partner-service", Domain: "fleet", Prefix: "FLEET_PARTNER", Path: "/internal/fleet-partner/v1/admin", Definitions: map[string]Definition{
			"organizations":          makeDef("fleet", "organizations", "fleet.organizations.read", []string{"country", "currency", "timezone"}, nil, nil),
			"onboarding-stages":      makeDef("fleet", "onboarding-stages", "fleet.onboarding_stages.read", []string{"stage"}, nil, []string{"organization"}),
			"organization-documents": makeDef("fleet", "organization-documents", "fleet.organization_documents.read", []string{"document_type", "expires_at"}, []string{"verification_source_version"}, []string{"organization", "media_object", "verification"}),
			"branches":               makeDef("fleet", "branches", "fleet.branches.read", []string{"branch_type", "timezone", "geofence"}, nil, []string{"organization"}),
			"departments":            makeDef("fleet", "departments", "fleet.departments.read", []string{"cost_centre"}, nil, []string{"organization", "branch", "parent_department"}),
			// Deliberately excludes names, contact coordinates, invitation secrets
			// and identity-provider identifiers. Company IAM remains separate from
			// delegated Headquarters authorization.
			"organization-staff":   makeDef("fleet", "organization-staff", "fleet.organization_staff.read", []string{"job_title"}, []string{"role_version"}, []string{"organization"}),
			"role-bindings":        makeDef("fleet", "role-bindings", "fleet.role_bindings.read", []string{"scope_type", "effective_state"}, nil, []string{"organization", "organization_staff", "role", "scope"}),
			"provider-memberships": makeDef("fleet", "provider-memberships", "fleet.provider_memberships.read", []string{"service_type", "provider_category", "relationship_type", "onboarding_source"}, nil, []string{"organization", "home_branch", "provider"}),
			"assets":               makeDef("fleet", "assets", "fleet.assets.read", []string{"asset_type", "ownership_type", "lifecycle", "assignment_active"}, nil, []string{"organization", "branch", "platform_vehicle"}),
			"asset-assignments":    makeDef("fleet", "asset-assignments", "fleet.asset_assignments.read", []string{"assignment_type", "start_at", "end_at"}, nil, []string{"organization", "asset", "provider_membership", "shift"}),
			"asset-documents":      makeDef("fleet", "asset-documents", "fleet.asset_documents.read", []string{"document_type", "expires_at"}, nil, []string{"organization", "asset", "media_object", "verification"}),
			"contracts":            makeDef("fleet", "contracts", "fleet.contracts.read", []string{"effective_from", "effective_until", "currency"}, nil, []string{"organization", "branch", "customer", "quotation"}),
			// CRM contact coordinates and display names are intentionally omitted;
			// Admin sees only the record's consent/purpose posture and owner refs.
			"crm-contacts":        makeDef("fleet", "crm-contacts", "fleet.crm_contacts.read", []string{"preferred_channel", "contact_purpose", "consent"}, nil, []string{"organization", "customer"}),
			"quotations":          makeDef("fleet", "quotations", "fleet.quotations.read", []string{"currency", "valid_until"}, []string{"current_version", "total_amount_minor"}, []string{"organization", "branch", "customer", "opportunity", "contract_approval"}),
			"approval-requests":   makeDef("fleet", "approval-requests", "fleet.approval_requests.read", []string{"resource_type", "action", "expires_at"}, []string{"current_step"}, []string{"organization", "policy", "resource"}),
			"wallet-transactions": makeDef("fleet", "wallet-transactions", "fleet.wallet_transactions.read", []string{"direction", "category", "currency", "freshness"}, []string{"amount_minor", "source_version"}, []string{"organization", "branch", "wallet", "transaction", "subject"}),
			"private-orders":      makeDef("fleet", "private-orders", "fleet.private_orders.read", []string{"source", "priority", "timezone"}, nil, []string{"organization", "branch", "customer", "contract", "quotation"}),
			"recurring-orders":    makeDef("fleet", "recurring-orders", "fleet.recurring_orders.read", []string{"recurrence_type", "timezone", "next_run_at", "missed_run_policy"}, []string{"attempts"}, []string{"organization", "branch", "customer", "contract"}),
			// Manifests use their own capability because they expose consolidated
			// private routing/shipment references.
			"manifests":           makeDef("fleet", "manifests", "fleet.private_manifests.read", []string{"route_reference"}, nil, []string{"organization", "branch", "provider_membership", "route_plan"}),
			"route-plans":         makeDef("fleet", "route-plans", "fleet.route_plans.read", []string{"route_type", "execution_service", "distance_unit"}, []string{"planned_duration_seconds", "optimization_version"}, []string{"organization", "branch", "dispatch_plan", "replacement_route", "provider_membership"}),
			"route-optimizations": makeDef("fleet", "route-optimizations", "fleet.route_optimizations.read", []string{"provider_reference"}, []string{"route_version", "optimization_version", "result_version", "estimated_duration_seconds"}, []string{"organization", "route_plan"}),
			"operational-alerts":  makeDef("fleet", "operational-alerts", "fleet.operational_alerts.read", []string{"alert_type", "severity", "source_type", "sla_due_at"}, nil, []string{"organization", "branch", "source", "route_plan", "assignment", "shipment"}),
			"incidents":           makeDef("fleet", "incidents", "fleet.incidents.read", []string{"incident_type", "severity", "occurred_at"}, nil, []string{"organization", "branch", "route", "assignment", "trip"}),
			"sla-measurements":    makeDef("fleet", "sla-measurements", "fleet.sla_measurements.read", []string{"metric_code", "unit", "target", "measured", "period_start", "period_end"}, []string{"formula_version"}, []string{"organization", "contract", "customer", "agreement"}),
			"audit-records":       makeDef("fleet", "audit-records", "fleet.audit_records.read", []string{"action", "resource_type"}, nil, []string{"organization", "resource"}),
			"shipments":           makeDef("fleet", "shipments", "fleet.shipments.read", []string{"planning", "custody", "return"}, nil, []string{"order", "branch"}),
			"private-assignments": makeDef("fleet", "private-assignments", "fleet.private_assignments.read", []string{"execution_service", "work_origin"}, nil, []string{"provider", "vehicle", "shipment", "order"}),
			"execution-links":     makeDef("fleet", "execution-links", "fleet.execution_links.read", []string{"execution_service"}, nil, []string{"provider", "vehicle", "shipment", "assignment", "response", "canonical_mission"}),
			// Payroll runs (periods) and their per-provider entries. Gross,
			// deduction and net are minor-unit integers; item breakdowns and
			// wallet references are not disclosed.
			"payroll-runs":    makeDef("fleet", "payroll-runs", "fleet.payroll_runs.read", []string{"period_start", "period_end", "currency"}, []string{"calculation_version"}, []string{"organization", "branch"}),
			"payroll-entries": makeDef("fleet", "payroll-entries", "fleet.payroll_entries.read", []string{"currency"}, []string{"calculation_version", "gross_minor", "deduction_minor", "net_minor"}, []string{"organization", "payroll_run", "provider_membership"}),
			"investigations":  {Kind: "investigations", Capability: "fleet.investigations.read", SourceContract: "fleet.admin-investigation.v2", Dimensions: []string{"subject_kind", "category", "severity", "occurred_on", "finding", "closure"}, References: []string{"organization", "shipment", "private_assignment", "execution_link", "organization_subject", "asset", "contract", "incident", "route_plan", "route_optimization", "sla_measurement"}},
		}},
	}
	for i := range profiles {
		if profiles[i].Domain == "dispatch" {
			for kind, contract := range map[string]string{"incident-recovery-status": "dispatch.admin-incident-recovery-status.v1", "return-execution-status": "dispatch.admin-return-execution.v1"} {
				definition := profiles[i].Definitions[kind]
				definition.SourceContract = contract
				profiles[i].Definitions[kind] = definition
			}
			definition := profiles[i].Definitions["handover-states"]
			definition.SourceContract = "dispatch.admin-handover-state.v1"
			profiles[i].Definitions["handover-states"] = definition
		}
		if profiles[i].Domain == "customer" {
			work := profiles[i].Definitions["review-work-items"]
			work.SourceContract = "customer.admin-review-work-item-state.v1"
			profiles[i].Definitions["review-work-items"] = work
			definition := profiles[i].Definitions["review-states"]
			definition.SourceContract = "customer.admin-review-state.v1"
			profiles[i].Definitions["review-states"] = definition
		}
		if profiles[i].Domain == "hauling" {
			cargo := profiles[i].Definitions["booking-cargo-inputs"]
			cargo.SourceContract = "hauling.admin-booking-cargo-inputs.v1"
			profiles[i].Definitions["booking-cargo-inputs"] = cargo
			eligibility := profiles[i].Definitions["product-eligibility"]
			eligibility.SourceContract = "hauling.admin-product-eligibility.v1"
			profiles[i].Definitions["product-eligibility"] = eligibility
			fit := profiles[i].Definitions["fit-decisions"]
			fit.SourceContract = "hauling.admin-fit-decision.v1"
			profiles[i].Definitions["fit-decisions"] = fit
			restriction := profiles[i].Definitions["restrictions"]
			restriction.SourceContract = "hauling.admin-authority-restriction.v1"
			profiles[i].Definitions["restrictions"] = restriction
			definition := profiles[i].Definitions["trucks"]
			definition.SourceContract = "hauling.admin-truck-capability.v2"
			profiles[i].Definitions["trucks"] = definition
		}
		if profiles[i].Domain == "dispatch" || profiles[i].Domain == "hauling" {
			definition := profiles[i].Definitions["custody-missions"]
			definition.Custody = true
			// The larger disclosure requires a new approved source contract;
			// an old v1 owner/governance approval cannot authorize this shape.
			definition.SourceContract = profiles[i].Domain + ".admin-custody.v2"
			profiles[i].Definitions["custody-missions"] = definition
		}
	}
	return append(profiles, VendorProfile(), WalletProfile(), ReferralProfile(), SupportProfile(), VerificationProfile(), NotificationProfile(), PartnerProfile())
}

func ForOwner(owner string) (Profile, bool) {
	for _, profile := range Profiles() {
		if profile.Owner == owner {
			return profile, true
		}
	}
	return Profile{}, false
}
func ForDomain(domain string) (Profile, bool) {
	for _, profile := range Profiles() {
		if profile.Domain == domain {
			return profile, true
		}
	}
	return Profile{}, false
}
