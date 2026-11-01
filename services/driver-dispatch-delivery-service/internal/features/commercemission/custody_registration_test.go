package commercemission

import (
	"testing"

	"cosmicforge/logistics/shared/go/dispatchcommerce"
)

// Vendor sends a parcel-level manifest identity on each parcel that differs
// from the consignment manifest on its pickup stop. Custody must still see
// every parcel under the stop it is collected at.
func TestCustodyRegistrationGroupsPackagesByPickupStop(t *testing.T) {
	stops := []dispatchcommerce.PickupStop{
		{StopRef: "stop-a", VendorRef: "v1", BranchRef: "b1", ManifestRef: "plan-1-stop-a", ManifestVersion: 1, ParcelRefs: []string{"p1", "p2"}},
		{StopRef: "stop-b", VendorRef: "v2", BranchRef: "b2", ManifestRef: "plan-1-stop-b", ManifestVersion: 1, ParcelRefs: []string{"p3"}},
	}
	parcels := []dispatchcommerce.Parcel{
		{ParcelRef: "p1", PickupStopRef: "stop-a", ManifestRef: "p1-v1", ManifestVersion: 1, PackageCount: 1, WeightGrams: 900},
		{ParcelRef: "p2", PickupStopRef: "stop-a", ManifestRef: "p2-v1", ManifestVersion: 1, PackageCount: 2},
		{ParcelRef: "p3", PickupStopRef: "stop-b", ManifestRef: "p3-v1", ManifestVersion: 1, PackageCount: 1},
	}

	command := custodyRegistration("dcm_1", "cpo_1", "op_1", "corr_1", stops, parcels)
	if err := command.Normalize(); err != nil {
		t.Fatalf("registration must be a valid custody topology, got %v", err)
	}
	want := map[string][]string{"plan-1-stop-a": {"p1", "p2"}, "plan-1-stop-b": {"p3"}}
	for _, manifest := range command.Manifests {
		got := make([]string, 0, len(manifest.Packages))
		for _, pkg := range manifest.Packages {
			got = append(got, pkg.PackageRef)
		}
		expected := want[manifest.ManifestRef]
		if len(got) != len(expected) {
			t.Fatalf("manifest %s packages = %v, want %v", manifest.ManifestRef, got, expected)
		}
		for i := range got {
			if got[i] != expected[i] {
				t.Fatalf("manifest %s packages = %v, want %v", manifest.ManifestRef, got, expected)
			}
		}
	}
}

// The single-manifest shape (parcel and stop share one manifest ref) keeps
// working exactly as before.
func TestCustodyRegistrationSharedManifestRefStillValid(t *testing.T) {
	stops := []dispatchcommerce.PickupStop{{StopRef: "s1", VendorRef: "v", BranchRef: "b", ManifestRef: "m1", ManifestVersion: 1, ParcelRefs: []string{"p1"}}}
	parcels := []dispatchcommerce.Parcel{{ParcelRef: "p1", PickupStopRef: "s1", ManifestRef: "m1", ManifestVersion: 1, PackageCount: 1}}
	command := custodyRegistration("dcm_1", "cpo_1", "op_1", "corr_1", stops, parcels)
	if err := command.Normalize(); err != nil {
		t.Fatalf("Normalize: %v", err)
	}
	if len(command.Manifests) != 1 || len(command.Manifests[0].Packages) != 1 {
		t.Fatalf("unexpected manifests: %+v", command.Manifests)
	}
}
