package crm

import (
	"context"
	"strings"
	"sync"
	"time"
)

// CustomerPhotoDirectory gives the profile photo a customer chose to show
// vendors. It is the same public photo already shown beside their reviews.
type CustomerPhotoDirectory interface {
	Reviewer(ctx context.Context, customerID string) (name, photoURL string, err error)
}

// SetCustomerPhotos lets customer lists and pages show each customer's photo.
func (s *Service) SetCustomerPhotos(d CustomerPhotoDirectory) {
	s.photos = &photoCache{dir: d, ttl: 10 * time.Minute, items: map[string]photoEntry{}}
}

type photoEntry struct {
	url     string
	expires time.Time
}

type photoCache struct {
	dir   CustomerPhotoDirectory
	ttl   time.Duration
	mu    sync.Mutex
	items map[string]photoEntry
}

const photoCacheLimit = 5000

// photoAllowed keeps photos to real customers whose privacy is untouched.
func photoAllowed(p Profile) bool {
	return p.SubjectType == SubjectCustomer && p.PrivacyState == PrivacyActive &&
		p.MergeState != MergeSource && p.CustomerRef != nil && strings.TrimSpace(*p.CustomerRef) != ""
}

func (c *photoCache) get(ctx context.Context, customerID string, now time.Time) string {
	c.mu.Lock()
	if e, ok := c.items[customerID]; ok && now.Before(e.expires) {
		c.mu.Unlock()
		return e.url
	}
	c.mu.Unlock()
	_, url, err := c.dir.Reviewer(ctx, customerID)
	if err != nil {
		// A failed lookup costs only the photo; the initials show instead.
		return ""
	}
	c.mu.Lock()
	if len(c.items) >= photoCacheLimit {
		c.items = map[string]photoEntry{}
	}
	c.items[customerID] = photoEntry{url: url, expires: now.Add(c.ttl)}
	c.mu.Unlock()
	return url
}

// attachPhotos fills PhotoURL on each view, a few lookups at a time.
func (s *Service) attachPhotos(ctx context.Context, profiles []Profile, views []*ProfileView) {
	if s.photos == nil {
		return
	}
	now := s.now()
	sem := make(chan struct{}, 8)
	var wg sync.WaitGroup
	for i := range profiles {
		if !photoAllowed(profiles[i]) {
			continue
		}
		wg.Add(1)
		sem <- struct{}{}
		go func(i int) {
			defer wg.Done()
			defer func() { <-sem }()
			views[i].PhotoURL = s.photos.get(ctx, strings.TrimSpace(*profiles[i].CustomerRef), now)
		}(i)
	}
	wg.Wait()
}
