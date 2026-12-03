package integration_test

import (
	"context"
	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"encoding/json"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	fuelmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/models"
	inspectionsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/models"
	maintenancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
	workforcemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/models"
	workforcerepositories "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/repositories"
	workforceusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/workforce/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

func concurrentResults[T any](left, right func() (T, error)) ([]T, []error) {
	type result struct {
		value T
		err   error
	}
	results := make(chan result, 2)
	var wg sync.WaitGroup
	for _, run := range []func() (T, error){left, right} {
		wg.Add(1)
		go func(run func() (T, error)) {
			defer wg.Done()
			value, err := run()
			results <- result{value: value, err: err}
		}(run)
	}
	wg.Wait()
	close(results)
	values, errs := []T{}, []error{}
	for result := range results {
		values = append(values, result.value)
		errs = append(errs, result.err)
	}
	return values, errs
}

func requireSuccesses(t *testing.T, want int, errs []error) {
	t.Helper()
	got := 0
	for _, err := range errs {
		if err == nil {
			got++
		}
	}
	if got != want {
		t.Fatalf("successful concurrent operations=%d want=%d errors=%v", got, want, errs)
	}
}

func TestSection17And18Concurrency(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "Sections 17 18 concurrency", "S1718C-"+ids.New("reg"))
	branch := ids.New("brn")
	memberA, memberB := ids.New("mem"), ids.New("mem")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_branches(id,organization_id,code,name,timezone)VALUES($1,$2,'S1718C','Concurrency','UTC')`, branch, org.ID); err != nil {
		t.Fatal(err)
	}
	for i, member := range []string{memberA, memberB} {
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'ORGANIZATION_SPONSORED','ACTIVE')`, member, org.ID, "provider-concurrency-"+string(rune('A'+i))); err != nil {
			t.Fatal(err)
		}
	}
	scope := tenant.Context{OrganizationID: org.ID, OrganizationUserID: memberA, ActorType: tenant.ActorTypeOrganizationUser, ActorID: memberA, CorrelationID: "sections-17-18-concurrency"}
	now := time.Now().UTC().Truncate(time.Second)
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	w := workforceusecases.NewService(workforceusecases.Options{Repository: workforcerepositories.NewRepository(), Pool: pool, Events: publisher, Flags: workforceusecases.Flags{Workforce: true, Shifts: true, Leave: true, Qualifications: true, Training: true, Performance: true, Workers: true}, Now: func() time.Time { return now }})
	if _, err := w.CreateProfile(ctx, scope, workforceusecases.CreateProfileInput{BranchID: branch, MembershipID: memberA, EmployeeNumber: "EMP-CONCURRENCY", RelationshipType: "MANAGED_PROVIDER", Role: "DRIVER", StartDate: now}); err != nil {
		t.Fatal(err)
	}

	shiftA, err := w.CreateShift(ctx, scope, workforceusecases.CreateShiftInput{BranchID: branch, Name: "Overlap A", Role: "DRIVER", StartAt: now.Add(time.Hour), EndAt: now.Add(2 * time.Hour), Timezone: "UTC", RequiredCapacity: 1})
	if err != nil {
		t.Fatal(err)
	}
	shiftB, err := w.CreateShift(ctx, scope, workforceusecases.CreateShiftInput{BranchID: branch, Name: "Overlap B", Role: "DRIVER", StartAt: now.Add(90 * time.Minute), EndAt: now.Add(3 * time.Hour), Timezone: "UTC", RequiredCapacity: 1})
	if err != nil {
		t.Fatal(err)
	}
	shiftA, err = w.UpdateShift(ctx, scope, shiftA.ID, shiftA.Version, "", nil, nil, "PUBLISHED")
	if err != nil {
		t.Fatal(err)
	}
	shiftB, err = w.UpdateShift(ctx, scope, shiftB.ID, shiftB.Version, "", nil, nil, "PUBLISHED")
	if err != nil {
		t.Fatal(err)
	}
	assignments, assignmentErrs := concurrentResults(
		func() (workforcemodels.ShiftAssignment, error) {
			return w.AssignShift(ctx, scope, shiftA.ID, workforceusecases.AssignShiftInput{MembershipID: memberA})
		},
		func() (workforcemodels.ShiftAssignment, error) {
			return w.AssignShift(ctx, scope, shiftB.ID, workforceusecases.AssignShiftInput{MembershipID: memberA})
		},
	)
	requireSuccesses(t, 1, assignmentErrs)
	var assigned workforcemodels.ShiftAssignment
	for i, assignmentErr := range assignmentErrs {
		if assignmentErr == nil {
			assigned = assignments[i]
		}
	}
	_, attendanceErrs := concurrentResults(
		func() (workforcemodels.ShiftAssignment, error) {
			return w.AssignmentAction(ctx, scope, assigned.ID, "CHECKED_IN", "MANUAL", assigned.Version)
		},
		func() (workforcemodels.ShiftAssignment, error) {
			return w.AssignmentAction(ctx, scope, assigned.ID, "CANCELLED", "MANUAL", assigned.Version)
		},
	)
	requireSuccesses(t, 1, attendanceErrs)

	leave, err := w.CreateLeave(ctx, scope, workforceusecases.CreateLeaveInput{MembershipID: memberA, LeaveType: "ANNUAL", StartAt: now.Add(24 * time.Hour), EndAt: now.Add(25 * time.Hour)})
	if err != nil {
		t.Fatal(err)
	}
	_, leaveErrs := concurrentResults(
		func() (workforcemodels.Leave, error) {
			return w.LeaveAction(ctx, scope, leave.ID, "APPROVED", leave.Version)
		},
		func() (workforcemodels.Leave, error) {
			return w.LeaveAction(ctx, scope, leave.ID, "APPROVED", leave.Version)
		},
	)
	requireSuccesses(t, 1, leaveErrs)

	qualification, err := w.CreateQualification(ctx, scope, workforcemodels.Qualification{Code: "CONCURRENT", Name: "Concurrent qualification"})
	if err != nil {
		t.Fatal(err)
	}
	_, qualificationCreateErrs := concurrentResults(
		func() (workforcemodels.ProviderQualification, error) {
			return w.AddProviderQualification(ctx, scope, memberA, workforcemodels.ProviderQualification{QualificationID: qualification.ID})
		},
		func() (workforcemodels.ProviderQualification, error) {
			return w.AddProviderQualification(ctx, scope, memberA, workforcemodels.ProviderQualification{QualificationID: qualification.ID})
		},
	)
	requireSuccesses(t, 1, qualificationCreateErrs)
	providerQualifications, err := w.ListProviderQualifications(ctx, scope, memberA)
	if err != nil || len(providerQualifications) != 1 {
		t.Fatalf("provider qualifications=%d err=%v", len(providerQualifications), err)
	}
	providerQualification := providerQualifications[0]
	_, verificationErrs := concurrentResults(
		func() (workforcemodels.ProviderQualification, error) {
			return w.QualificationAction(ctx, scope, providerQualification.ID, "VERIFIED", "verification-a", providerQualification.Version)
		},
		func() (workforcemodels.ProviderQualification, error) {
			return w.QualificationAction(ctx, scope, providerQualification.ID, "REJECTED", "", providerQualification.Version)
		},
	)
	requireSuccesses(t, 1, verificationErrs)

	course, err := w.CreateCourse(ctx, scope, workforcemodels.Course{Code: "CONCURRENT", Title: "Concurrent completion", PassingScore: 70})
	if err != nil {
		t.Fatal(err)
	}
	_, completionErrs := concurrentResults(
		func() (workforcemodels.Completion, error) {
			return w.CompleteCourse(ctx, scope, course.ID, workforcemodels.Completion{MembershipID: memberA, Score: 90, CompletedAt: now})
		},
		func() (workforcemodels.Completion, error) {
			return w.CompleteCourse(ctx, scope, course.ID, workforcemodels.Completion{MembershipID: memberA, Score: 90, CompletedAt: now})
		},
	)
	requireSuccesses(t, 1, completionErrs)
	performance, performanceErrs := concurrentResults(
		func() (workforcemodels.PerformanceSnapshot, error) {
			return w.GeneratePerformance(ctx, scope, memberA, now.Add(-time.Hour), now)
		},
		func() (workforcemodels.PerformanceSnapshot, error) {
			return w.GeneratePerformance(ctx, scope, memberA, now.Add(-time.Hour), now)
		},
	)
	requireSuccesses(t, 2, performanceErrs)
	if performance[0].ID != performance[1].ID {
		t.Fatalf("performance replay IDs differ: %s %s", performance[0].ID, performance[1].ID)
	}

	a := newSection18(app.Section18Options{Pool: pool, Events: publisher, Flags: assetsmodels.Flags{Assets: true, Assignments: true, Inspections: true, Maintenance: true, Breakdowns: true, Inventory: true, Fuel: true, Workers: true}, Now: func() time.Time { return now }})
	asset, err := a.CreateAsset(ctx, scope, assetsmodels.Asset{BranchID: branch, AssetCode: "CONCURRENT-ASSET", AssetType: "TRUCK", OwnershipType: "OWNED"})
	if err != nil {
		t.Fatal(err)
	}
	_, assetAssignmentErrs := concurrentResults(
		func() (assetsmodels.Assignment, error) {
			return a.Assign(ctx, scope, asset.ID, assetsmodels.Assignment{ProviderMembershipID: memberA, AssignmentType: "PRIMARY", StartAt: now})
		},
		func() (assetsmodels.Assignment, error) {
			return a.Assign(ctx, scope, asset.ID, assetsmodels.Assignment{ProviderMembershipID: memberB, AssignmentType: "PRIMARY", StartAt: now})
		},
	)
	requireSuccesses(t, 1, assetAssignmentErrs)

	template, err := a.SaveTemplate(ctx, scope, "", 0, inspectionsmodels.Template{Name: "Concurrent safety", ChecklistItems: json.RawMessage(`[{"code":"brakes","required":true,"critical":true}]`), CriticalityRules: json.RawMessage(`{"criticalFailure":"BLOCK_ASSET"}`)})
	if err != nil {
		t.Fatal(err)
	}
	inspection, err := a.CreateInspection(ctx, scope, inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: template.ID, InspectorMembershipID: memberA})
	if err != nil {
		t.Fatal(err)
	}
	complete := func() (inspectionsmodels.Inspection, error) {
		return a.CompleteInspection(ctx, scope, inspection.ID, inspectionsmodels.CompleteInspectionInput{ExpectedVersion: inspection.Version, Answers: []inspectionsmodels.Answer{{ItemCode: "brakes", Passed: false}}, DefectSummary: json.RawMessage(`[{"code":"brakes"}]`)})
	}
	_, inspectionErrs := concurrentResults(complete, complete)
	requireSuccesses(t, 1, inspectionErrs)
	var workOrder maintenancemodels.WorkOrder
	workOrders, err := a.ListWorkOrders(ctx, scope)
	if err != nil {
		t.Fatal(err)
	}
	for _, candidate := range workOrders {
		if candidate.SourceType == "INSPECTION" && candidate.SourceReference == inspection.ID {
			workOrder = candidate
		}
	}
	if workOrder.ID == "" {
		t.Fatal("critical inspection did not create work order")
	}
	workOrder, err = a.UpdateWorkOrder(ctx, scope, workOrder.ID, "", maintenancemodels.WorkAction{ExpectedVersion: workOrder.Version, Status: "PENDING_APPROVAL"})
	if err != nil {
		t.Fatal(err)
	}
	_, workOrderErrs := concurrentResults(
		func() (maintenancemodels.WorkOrder, error) {
			approver := scope // Section 58.8: the submitter never approves.
			approver.ActorID, approver.OrganizationUserID = "work-order-approver", "work-order-approver"
			return a.UpdateWorkOrder(ctx, approver, workOrder.ID, "APPROVE", maintenancemodels.WorkAction{ExpectedVersion: workOrder.Version})
		},
		func() (maintenancemodels.WorkOrder, error) {
			return a.UpdateWorkOrder(ctx, scope, workOrder.ID, "", maintenancemodels.WorkAction{ExpectedVersion: workOrder.Version, Status: "CANCELLED"})
		},
	)
	requireSuccesses(t, 1, workOrderErrs)

	_, fuelErrs := concurrentResults(
		func() (fuelmodels.FuelRecord, error) {
			return a.CreateFuel(ctx, scope, fuelmodels.FuelRecord{AssetID: asset.ID, ProviderMembershipID: memberA, FuelOrEnergyType: "DIESEL", Quantity: 10, Unit: "L", SupplierReference: "duplicate-receipt", RecordedAt: now})
		},
		func() (fuelmodels.FuelRecord, error) {
			return a.CreateFuel(ctx, scope, fuelmodels.FuelRecord{AssetID: asset.ID, ProviderMembershipID: memberA, FuelOrEnergyType: "DIESEL", Quantity: 10, Unit: "L", SupplierReference: "duplicate-receipt", RecordedAt: now})
		},
	)
	requireSuccesses(t, 1, fuelErrs)

	a.SetApprovals(stubApprovals{})
	archiveAsset, err := a.CreateAsset(ctx, scope, assetsmodels.Asset{BranchID: branch, AssetCode: "CONCURRENT-LIFECYCLE", AssetType: "TRUCK", OwnershipType: "OWNED"})
	if err != nil {
		t.Fatal(err)
	}
	patch := assetsmodels.Asset{Capacity: -1, Odometer: -1, OperatingHours: -1}
	_, lifecycleErrs := concurrentResults(
		func() (assetsmodels.Asset, error) {
			return a.UpdateAsset(ctx, scope, archiveAsset.ID, archiveAsset.Version, patch, "ARCHIVE")
		},
		func() (assetsmodels.Asset, error) {
			retired, err := a.RetireAsset(ctx, scope, archiveAsset.ID, archiveAsset.Version, stubApprovalID)
			return retired.Asset, err
		},
	)
	requireSuccesses(t, 1, lifecycleErrs)
}
