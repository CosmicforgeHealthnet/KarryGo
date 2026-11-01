// Package customermedia builds the customer-facing image paths that sit
// alongside the opaque media references every customer view already carries.
//
// A media reference is a private object id owned by Media File Service. A
// customer cannot fetch it directly, so each view also returns a relative path
// to GET /api/v1/commerce/media/:ref, which streams the bytes only when the
// reference is attached to something the customer may see.
package customermedia

import (
	"encoding/json"
	"net/url"
	"strings"
)

// PathPrefix is the customer media read route, relative to the API origin.
const PathPrefix = "/api/v1/commerce/media/"

// URL returns the customer read path for one reference, or "" for a blank one.
func URL(ref string) string {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return ""
	}
	return PathPrefix + url.PathEscape(ref)
}

// URLs maps references onto read paths, preserving order and never returning nil.
func URLs(refs []string) []string {
	out := make([]string, 0, len(refs))
	for _, ref := range refs {
		if u := URL(ref); u != "" {
			out = append(out, u)
		}
	}
	return out
}

// RefsFromJSON reads a stored media list in either of its two shapes: an array
// of plain references, or an array of {"media_ref": ...} objects (brands).
func RefsFromJSON(raw json.RawMessage) []string {
	var items []json.RawMessage
	if len(raw) == 0 || json.Unmarshal(raw, &items) != nil {
		return []string{}
	}
	refs := make([]string, 0, len(items))
	for _, item := range items {
		var plain string
		if json.Unmarshal(item, &plain) == nil {
			refs = append(refs, plain)
			continue
		}
		var object struct {
			MediaRef string `json:"media_ref"`
		}
		if json.Unmarshal(item, &object) == nil {
			refs = append(refs, object.MediaRef)
		}
	}
	return refs
}

// URLsFromJSON is RefsFromJSON followed by URLs.
func URLsFromJSON(raw json.RawMessage) []string { return URLs(RefsFromJSON(raw)) }
