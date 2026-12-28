package modhost

import (
	"fmt"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
)

// CheckSharedDatabases refuses database settings that would let two modes
// write into each other's tables.
//
// The three modes can live in one database, one schema each (taxi, dispatch,
// hauling), with every mode's connection string naming its own schema:
//
//	postgres://.../driver_service?sslmode=disable&options=-c%20search_path%3Dtaxi%2Cpublic
//
// Each mode's SQL uses plain table names, so the schema a connection starts
// in decides whose tables it touches. Several modes share table names
// (verification_*, custody_*, referral_outbox, ...), so two modes on one
// database in the same schema would silently share those tables. That is the
// mistake this check catches.
//
// dsns maps a mode name to its connection string. A mode with an empty string
// is skipped: it uses its own built-in default, which is a database of its own.
func CheckSharedDatabases(dsns map[string]string) error {
	type target struct{ database, schema string }
	owners := map[target][]string{}

	modes := make([]string, 0, len(dsns))
	for mode := range dsns {
		modes = append(modes, mode)
	}
	sort.Strings(modes)

	for _, mode := range modes {
		dsn := strings.TrimSpace(dsns[mode])
		if dsn == "" {
			continue
		}
		cfg, err := pgx.ParseConfig(dsn)
		if err != nil {
			return fmt.Errorf("%s: database setting cannot be read: %w", mode, err)
		}
		key := target{
			database: fmt.Sprintf("%s:%d/%s", strings.ToLower(cfg.Host), cfg.Port, cfg.Database),
			schema:   FirstSchema(cfg.RuntimeParams),
		}
		owners[key] = append(owners[key], mode)
	}

	var clashes []string
	for key, modes := range owners {
		if len(modes) < 2 {
			continue
		}
		clashes = append(clashes, fmt.Sprintf("%s share database %s in schema %q", strings.Join(modes, " and "), key.database, key.schema))
	}
	if len(clashes) == 0 {
		return nil
	}
	sort.Strings(clashes)
	return fmt.Errorf("modes would share tables: %s; give each mode its own schema with options=-c search_path=<mode>,public in its database URL", strings.Join(clashes, "; "))
}

// FirstSchema is the schema a connection with these run-time settings creates
// and looks up tables in: the first entry of its search_path. The search_path
// can be set directly (search_path=taxi,public) or through the options setting
// (options=-c search_path=taxi,public). With neither, Postgres falls back to
// "public" (the "$user" schema normally does not exist).
func FirstSchema(params map[string]string) string {
	path := strings.TrimSpace(params["search_path"])
	if path == "" {
		path = searchPathFromOptions(params["options"])
	}
	for _, part := range strings.Split(path, ",") {
		part = strings.Trim(strings.TrimSpace(part), `"`)
		if part == "" || part == "$user" {
			continue
		}
		return part
	}
	return "public"
}

// searchPathFromOptions reads search_path out of a libpq options string such
// as "-c search_path=taxi,public -c statement_timeout=5s". Later settings win,
// matching how Postgres applies them.
func searchPathFromOptions(options string) string {
	fields := strings.Fields(options)
	path := ""
	for i := 0; i < len(fields); i++ {
		setting := ""
		switch {
		case fields[i] == "-c" && i+1 < len(fields):
			setting = fields[i+1]
			i++
		case strings.HasPrefix(fields[i], "-c"):
			setting = strings.TrimPrefix(fields[i], "-c")
		case strings.HasPrefix(fields[i], "--"):
			setting = strings.TrimPrefix(fields[i], "--")
		default:
			continue
		}
		name, value, ok := strings.Cut(setting, "=")
		if ok && strings.ReplaceAll(strings.TrimSpace(name), "-", "_") == "search_path" {
			path = value
		}
	}
	return path
}
