package promotions

import "context"

// labelQueries names each kind of scope reference from the vendor's own
// catalogue, so an offer page can say "Jollof rice" instead of an id.
var labelQueries = map[string]string{
	"ITEM": `SELECT id, name FROM food_items WHERE business_id=$1 AND id = ANY($2)
		UNION ALL SELECT id, name FROM shop_products WHERE business_id=$1 AND id = ANY($2)`,
	"VARIANT": `SELECT v.id, i.name || ' · ' || v.name FROM food_item_variants v JOIN food_items i ON i.id=v.item_id
		WHERE v.business_id=$1 AND v.id = ANY($2)
		UNION ALL SELECT v.id, p.name || ' · ' || v.name FROM shop_variants v JOIN shop_products p ON p.id=v.product_id
		WHERE v.business_id=$1 AND v.id = ANY($2)`,
	"CATEGORY":         `SELECT id, name FROM shop_categories WHERE business_id=$1 AND id = ANY($2)`,
	"CUSTOMER_SEGMENT": `SELECT id, name FROM crm_segments WHERE business_id=$1 AND id = ANY($2)`,
	"BRANCH":           `SELECT id, display_name FROM vendor_branches WHERE business_id=$1 AND id = ANY($2)`,
}

// attachLabels fills in names for scopes and bundle items. A failed lookup
// only leaves that name empty; the offer itself is unaffected.
func (s *Service) attachLabels(ctx context.Context, q queryRows, c *Campaign) {
	refs := map[string][]string{}
	for _, sc := range c.Scopes {
		refs[sc.Type] = append(refs[sc.Type], sc.Ref)
	}
	for _, b := range c.BundleRequirements {
		refs["ITEM"] = append(refs["ITEM"], b.ItemRef)
		if b.VariantRef != "" {
			refs["VARIANT"] = append(refs["VARIANT"], b.VariantRef)
		}
	}
	names := map[string]map[string]string{}
	for kind, ids := range refs {
		query, ok := labelQueries[kind]
		if !ok || len(ids) == 0 {
			continue
		}
		rows, err := q.Query(ctx, query, c.BusinessID, ids)
		if err != nil {
			continue
		}
		found := map[string]string{}
		for rows.Next() {
			var id, name string
			if rows.Scan(&id, &name) == nil {
				found[id] = name
			}
		}
		rows.Close()
		names[kind] = found
	}
	for i := range c.Scopes {
		c.Scopes[i].Label = names[c.Scopes[i].Type][c.Scopes[i].Ref]
	}
	for i := range c.BundleRequirements {
		c.BundleRequirements[i].ItemLabel = names["ITEM"][c.BundleRequirements[i].ItemRef]
		c.BundleRequirements[i].VariantLabel = names["VARIANT"][c.BundleRequirements[i].VariantRef]
	}
}
