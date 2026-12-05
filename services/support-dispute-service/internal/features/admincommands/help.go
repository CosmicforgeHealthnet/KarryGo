package admincommands

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"regexp"
	"strconv"
	"strings"

	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/jackc/pgx/v5"
)

// HelpCentreID is the single help centre every FAQ command addresses.
const HelpCentreID = "karryam"

// HelpOutcome is the owner's report on every applied help-centre command.
const HelpOutcome = "APPLIED_BY_SUPPORT_HELP_CENTRE"

// helpActions are the help-centre actions. Centralized Admin authorizes them
// (HQ permission, scope and signed policy); Support records and serves the
// content through its own tables and public FAQ route.
var helpActions = map[string]bool{
	"CREATE_HELP_ARTICLE": true, "UPDATE_HELP_ARTICLE": true, "PUBLISH_HELP_ARTICLE": true, "UNPUBLISH_HELP_ARTICLE": true,
	"CREATE_HELP_CATEGORY": true, "UPDATE_HELP_CATEGORY": true, "RETIRE_HELP_CATEGORY": true, "RESTORE_HELP_CATEGORY": true,
}

// IsHelpAction reports whether an action belongs to the help centre.
func IsHelpAction(action string) bool { return helpActions[action] }

var categoryCode = regexp.MustCompile(`^[a-z][a-z0-9_-]{0,31}$`)

func contentDigest(parts ...string) string {
	h := sha256.New()
	for _, part := range parts {
		h.Write([]byte(part))
		h.Write([]byte{0})
	}
	return hex.EncodeToString(h.Sum(nil))
}

func sortOrder(raw string) (int, bool) {
	if raw == "" {
		return 0, true
	}
	value, err := strconv.Atoi(raw)
	return value, err == nil && value >= 0 && value <= 100000
}

func (e Executor) applyHelp(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	if in.SubjectKind != "help-centres" || in.SubjectID != HelpCentreID {
		return admincommand.Transition{}, admincommand.ErrNotFound
	}
	var centre string
	if err := tx.QueryRow(ctx, `SELECT id FROM help_centres WHERE id=$1 FOR SHARE`, in.SubjectID).Scan(&centre); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return admincommand.Transition{}, admincommand.ErrNotFound
		}
		return admincommand.Transition{}, err
	}
	if strings.HasSuffix(in.Action, "_ARTICLE") {
		return e.applyArticle(ctx, tx, in)
	}
	return e.applyCategory(ctx, tx, in)
}

func requireActiveCategory(ctx context.Context, tx pgx.Tx, code string) error {
	if code == "" {
		return nil
	}
	var status string
	err := tx.QueryRow(ctx, `SELECT status FROM help_categories WHERE code=$1 AND help_centre_id=$2 FOR SHARE`, code, HelpCentreID).Scan(&status)
	if errors.Is(err, pgx.ErrNoRows) || err == nil && status != "ACTIVE" {
		return admincommand.ErrRejected
	}
	return err
}

func recordHelpHistory(ctx context.Context, tx pgx.Tx, in admincommand.Execution, kind, prior, next string, version int64, title, body *string) error {
	var digest *string
	if title != nil || body != nil {
		value := contentDigest(deref(title), deref(body))
		digest = &value
	}
	_, err := tx.Exec(ctx, `INSERT INTO help_content_history(item_kind,item_ref,action,prior_state,resulting_state,version,title,body,content_sha256,staff_ref,reason_code,operation_id) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`, kind, in.CaseRef, in.Action, prior, next, version, title, body, digest, in.Staff, in.ReasonCode, in.OperationID)
	return err
}

func deref(value *string) string {
	if value == nil {
		return ""
	}
	return *value
}

func articleState(published bool) string {
	if published {
		return "PUBLISHED"
	}
	return "DRAFT"
}

func (e Executor) applyArticle(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	id, ok := parseID(in.CaseRef)
	if !ok {
		return out, admincommand.ErrInvalid
	}
	var version int64
	var published bool
	var title, body, audience string
	var category *string
	var order int
	err := tx.QueryRow(ctx, `SELECT admin_version,is_published,title,body,audience,category,sort_order FROM help_articles WHERE id=$1 AND help_centre_id=$2 FOR UPDATE`, id, HelpCentreID).Scan(&version, &published, &title, &body, &audience, &category, &order)
	exists := err == nil
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return out, err
	}
	if !exists {
		version = 0
	}
	if version != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	prior := "NONE"
	if exists {
		prior = articleState(published)
	}
	next := prior
	switch in.Action {
	case "CREATE_HELP_ARTICLE", "UPDATE_HELP_ARTICLE":
		if in.Action == "CREATE_HELP_ARTICLE" && exists || in.Action == "UPDATE_HELP_ARTICLE" && !exists {
			return out, admincommand.ErrConflict
		}
		changed := false
		if v, ok := in.Params["title"]; ok {
			title, changed = v, true
		}
		if v, ok := in.Params["body"]; ok {
			body, changed = v, true
		}
		if v, ok := in.Params["audience"]; ok {
			audience, changed = strings.ToLower(v), true
		}
		if v, ok := in.Params["category_code"]; ok {
			if !categoryCode.MatchString(v) {
				return out, admincommand.ErrRejected
			}
			if err := requireActiveCategory(ctx, tx, v); err != nil {
				return out, err
			}
			category, changed = &v, true
		}
		if v, ok := in.Params["sort_order"]; ok {
			parsed, valid := sortOrder(v)
			if !valid {
				return out, admincommand.ErrRejected
			}
			order, changed = parsed, true
		}
		if !changed {
			return out, admincommand.ErrRejected
		}
		if in.Action == "CREATE_HELP_ARTICLE" {
			next = "DRAFT"
			_, err = tx.Exec(ctx, `INSERT INTO help_articles(id,help_centre_id,audience,category,title,body,sort_order,is_published,admin_version,created_by,updated_by) VALUES($1,$2,$3,$4,$5,$6,$7,false,1,$8,$8)`, id, HelpCentreID, audience, category, title, body, order, in.Staff)
		} else {
			_, err = tx.Exec(ctx, `UPDATE help_articles SET audience=$2,category=$3,title=$4,body=$5,sort_order=$6,admin_version=admin_version+1,updated_by=$7,updated_at=now() WHERE id=$1 AND admin_version=$8`, id, audience, category, title, body, order, in.Staff, version)
		}
		if err != nil {
			return out, err
		}
		if err = recordHelpHistory(ctx, tx, in, "ARTICLE", prior, next, version+1, &title, &body); err != nil {
			return out, err
		}
	case "PUBLISH_HELP_ARTICLE", "UNPUBLISH_HELP_ARTICLE":
		publish := in.Action == "PUBLISH_HELP_ARTICLE"
		if !exists || published == publish {
			return out, admincommand.ErrRejected
		}
		if publish && category != nil {
			if err := requireActiveCategory(ctx, tx, *category); err != nil {
				return out, err
			}
		}
		next = articleState(publish)
		if _, err = tx.Exec(ctx, `UPDATE help_articles SET is_published=$2,published_at=CASE WHEN $2 THEN now() ELSE published_at END,admin_version=admin_version+1,updated_by=$3,updated_at=now() WHERE id=$1 AND admin_version=$4`, id, publish, in.Staff, version); err != nil {
			return out, err
		}
		if err = recordHelpHistory(ctx, tx, in, "ARTICLE", prior, next, version+1, nil, nil); err != nil {
			return out, err
		}
	default:
		return out, admincommand.ErrInvalid
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: next, Outcome: HelpOutcome}, nil
}

func (e Executor) applyCategory(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	if !categoryCode.MatchString(in.CaseRef) {
		return out, admincommand.ErrInvalid
	}
	var version int64
	var status, name string
	var description *string
	var order int
	err := tx.QueryRow(ctx, `SELECT admin_version,status,name,description,sort_order FROM help_categories WHERE code=$1 AND help_centre_id=$2 FOR UPDATE`, in.CaseRef, HelpCentreID).Scan(&version, &status, &name, &description, &order)
	exists := err == nil
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return out, err
	}
	if !exists {
		version = 0
	}
	if version != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	prior := "NONE"
	if exists {
		prior = status
	}
	next := prior
	switch in.Action {
	case "CREATE_HELP_CATEGORY", "UPDATE_HELP_CATEGORY":
		if in.Action == "CREATE_HELP_CATEGORY" && exists || in.Action == "UPDATE_HELP_CATEGORY" && !exists {
			return out, admincommand.ErrConflict
		}
		changed := false
		if v, ok := in.Params["name"]; ok {
			name, changed = v, true
		}
		if v, ok := in.Params["description"]; ok {
			description, changed = &v, true
		}
		if v, ok := in.Params["sort_order"]; ok {
			parsed, valid := sortOrder(v)
			if !valid {
				return out, admincommand.ErrRejected
			}
			order, changed = parsed, true
		}
		if !changed {
			return out, admincommand.ErrRejected
		}
		if in.Action == "CREATE_HELP_CATEGORY" {
			next = "ACTIVE"
			_, err = tx.Exec(ctx, `INSERT INTO help_categories(code,help_centre_id,name,description,sort_order,admin_version,created_by,updated_by) VALUES($1,$2,$3,$4,$5,1,$6,$6)`, in.CaseRef, HelpCentreID, name, description, order, in.Staff)
		} else {
			_, err = tx.Exec(ctx, `UPDATE help_categories SET name=$2,description=$3,sort_order=$4,admin_version=admin_version+1,updated_by=$5,updated_at=now() WHERE code=$1 AND admin_version=$6`, in.CaseRef, name, description, order, in.Staff, version)
		}
		if err != nil {
			return out, err
		}
		if err = recordHelpHistory(ctx, tx, in, "CATEGORY", prior, next, version+1, &name, description); err != nil {
			return out, err
		}
	case "RETIRE_HELP_CATEGORY", "RESTORE_HELP_CATEGORY":
		target := "RETIRED"
		if in.Action == "RESTORE_HELP_CATEGORY" {
			target = "ACTIVE"
		}
		if !exists || status == target {
			return out, admincommand.ErrRejected
		}
		next = target
		if _, err = tx.Exec(ctx, `UPDATE help_categories SET status=$2,admin_version=admin_version+1,updated_by=$3,updated_at=now() WHERE code=$1 AND admin_version=$4`, in.CaseRef, target, in.Staff, version); err != nil {
			return out, err
		}
		if err = recordHelpHistory(ctx, tx, in, "CATEGORY", prior, next, version+1, nil, nil); err != nil {
			return out, err
		}
	default:
		return out, admincommand.ErrInvalid
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: next, Outcome: HelpOutcome}, nil
}
