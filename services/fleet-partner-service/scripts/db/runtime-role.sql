-- W3 / spec 57.8: least-privilege runtime role for fleet-partner-service.
--
-- Run as the migration owner (the role that owns the service schema), after
-- migrations, on every deploy. It is idempotent: re-running it converges the
-- grants, including for tables added by new migrations.
--
--   psql "$FLEET_PARTNER_MIGRATION_DATABASE_URL" -v ON_ERROR_STOP=1 -f scripts/db/runtime-role.sql
--
-- fleet_partner_runtime is a NOLOGIN group role. The application's login
-- user is made a member of it (GRANT fleet_partner_runtime TO <app_user>;)
-- and the service's FLEET_PARTNER_DATABASE_URL uses that login user with
-- MIGRATION=false. Migrations keep running as the owner.
--
-- What the role gets: USAGE on the schema, SELECT/INSERT/UPDATE/DELETE on
-- tables, USAGE/SELECT on sequences, EXECUTE on functions. What it never
-- gets: CREATE (no DDL), TRUNCATE, ownership, and UPDATE/DELETE on any
-- append-only table (every table guarded by an immutability trigger). The
-- trigger remains the first line; the missing grant is the second.

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'fleet_partner_runtime') THEN
        CREATE ROLE fleet_partner_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
    END IF;
END
$$;

DO $$
DECLARE
    schema_name text := current_schema();
    append_only record;
BEGIN
    EXECUTE format('GRANT USAGE ON SCHEMA %I TO fleet_partner_runtime', schema_name);
    -- No DDL: neither the role nor PUBLIC may create objects in the schema.
    EXECUTE format('REVOKE CREATE ON SCHEMA %I FROM fleet_partner_runtime', schema_name);
    EXECUTE format('REVOKE CREATE ON SCHEMA %I FROM PUBLIC', schema_name);

    EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA %I FROM fleet_partner_runtime', schema_name);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA %I TO fleet_partner_runtime', schema_name);
    EXECUTE format('GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA %I TO fleet_partner_runtime', schema_name);
    EXECUTE format('GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA %I TO fleet_partner_runtime', schema_name);

    -- Append-only tables: every table whose BEFORE UPDATE/DELETE trigger
    -- calls an immutability function.
    FOR append_only IN
        SELECT DISTINCT c.relname
        FROM pg_trigger t
        JOIN pg_class c ON c.oid = t.tgrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_proc p ON p.oid = t.tgfoid
        WHERE n.nspname = schema_name AND NOT t.tgisinternal
          AND (p.proname = 'fleet_partner_forbid_mutation' OR p.proname LIKE 'reject\_%' OR p.proname LIKE '%\_immutable')
    LOOP
        EXECUTE format('REVOKE UPDATE, DELETE, TRUNCATE ON %I.%I FROM fleet_partner_runtime', schema_name, append_only.relname);
    END LOOP;
END
$$;
