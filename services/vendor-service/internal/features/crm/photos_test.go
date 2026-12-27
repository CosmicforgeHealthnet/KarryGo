package crm

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"
)

type fakePhotos struct {
	calls atomic.Int32
	fail  bool
}

func (f *fakePhotos) Reviewer(_ context.Context, id string) (string, string, error) {
	f.calls.Add(1)
	if f.fail {
		return "", "", errors.New("down")
	}
	return "Ada", "https://cdn.example/" + id + ".jpg", nil
}

func TestAttachPhotosOnlyForVisibleCustomers(t *testing.T) {
	ref := func(s string) *string { return &s }
	dir := &fakePhotos{}
	s := &Service{now: time.Now}
	s.SetCustomerPhotos(dir)
	profiles := []Profile{
		{SubjectType: SubjectCustomer, PrivacyState: PrivacyActive, CustomerRef: ref("c1")},
		{SubjectType: SubjectCustomer, PrivacyState: PrivacyRestricted, CustomerRef: ref("c2")},
		{SubjectType: SubjectGuest, PrivacyState: PrivacyActive, GuestRef: ref("g1")},
		{SubjectType: SubjectCustomer, PrivacyState: PrivacyActive, CustomerRef: ref("c1"), MergeState: MergeSource},
	}
	views := make([]*ProfileView, len(profiles))
	for i := range profiles {
		v := ViewOf(profiles[i])
		views[i] = &v
	}
	s.attachPhotos(context.Background(), profiles, views)
	if views[0].PhotoURL != "https://cdn.example/c1.jpg" {
		t.Fatalf("customer photo = %q", views[0].PhotoURL)
	}
	for i := 1; i < len(views); i++ {
		if views[i].PhotoURL != "" {
			t.Fatalf("view %d should have no photo, got %q", i, views[i].PhotoURL)
		}
	}
	s.attachPhotos(context.Background(), profiles[:1], views[:1])
	if got := dir.calls.Load(); got != 1 {
		t.Fatalf("second lookup should come from cache, calls = %d", got)
	}
}

func TestAttachPhotosFailureLeavesInitials(t *testing.T) {
	ref := "c9"
	s := &Service{now: time.Now}
	s.SetCustomerPhotos(&fakePhotos{fail: true})
	p := Profile{SubjectType: SubjectCustomer, PrivacyState: PrivacyActive, CustomerRef: &ref}
	v := ViewOf(p)
	s.attachPhotos(context.Background(), []Profile{p}, []*ProfileView{&v})
	if v.PhotoURL != "" {
		t.Fatalf("failed lookup should leave no photo, got %q", v.PhotoURL)
	}
}
