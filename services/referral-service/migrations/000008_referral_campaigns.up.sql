-- Referral campaigns: Marketing-run, time-boxed, budgeted variations of the
-- programme's reward amounts, with versioned creative, terms and a
-- leaderboard. Configuration versions, terms, lifecycle events, terms
-- acceptances and closed activity periods are immutable once written.

-- The programme is the administrative subject every campaign command
-- addresses (a campaign is a case under it), so Headquarters needs exactly one
-- signed owner context to manage every campaign.
CREATE TABLE IF NOT EXISTS referral_programmes (
    id          text PRIMARY KEY CHECK (id ~ '^[a-z0-9][a-z0-9-]{1,39}$'),
    status      text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE')),
    version     bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now()
);
INSERT INTO referral_programmes (id) VALUES ('karryam') ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS referral_campaigns (
    code                    text PRIMARY KEY CHECK (code ~ '^[A-Z0-9][A-Z0-9_-]{2,39}$'),
    programme_id            text NOT NULL REFERENCES referral_programmes (id),
    status                  text NOT NULL CHECK (status IN ('DRAFT', 'SCHEDULED', 'ACTIVE', 'PAUSED', 'ENDED', 'CANCELLED')),
    -- Administrative version: every lifecycle change, by an operator or by
    -- the scheduler, increments it; commands are fenced on it.
    version                 bigint NOT NULL CHECK (version > 0),
    current_config_version  int NOT NULL CHECK (current_config_version > 0),
    live_config_version     int CHECK (live_config_version > 0 AND live_config_version <= current_config_version),
    budget_kobo             bigint NOT NULL CHECK (budget_kobo >= 0 AND budget_kobo <= 10000000000000),
    budget_exhausted_at     timestamptz,
    activated_at            timestamptz,
    ended_at                timestamptz,
    created_by              text NOT NULL,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    CHECK (status IN ('DRAFT', 'CANCELLED') OR live_config_version IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS referral_campaigns_status_idx ON referral_campaigns (status);

CREATE TABLE IF NOT EXISTS referral_campaign_terms (
    campaign_code   text NOT NULL REFERENCES referral_campaigns (code),
    terms_version   int NOT NULL CHECK (terms_version > 0),
    title           text NOT NULL CHECK (length(title) BETWEEN 1 AND 160),
    body            text NOT NULL CHECK (length(body) BETWEEN 1 AND 8192),
    content_sha256  text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
    created_by      text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (campaign_code, terms_version)
);

CREATE TABLE IF NOT EXISTS referral_campaign_versions (
    campaign_code                 text NOT NULL REFERENCES referral_campaigns (code),
    config_version                int NOT NULL CHECK (config_version > 0),
    name                          text NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    description                   text NOT NULL DEFAULT '' CHECK (length(description) <= 512),
    audience                      text NOT NULL CHECK (audience IN ('CUSTOMER', 'DRIVER', 'BOTH')),
    -- Lower-cased market (state) names; empty means every market.
    markets                       text[] NOT NULL DEFAULT '{}',
    starts_at                     timestamptz NOT NULL,
    ends_at                       timestamptz NOT NULL,
    -- NULL means "use the programme's standard amount" for that reward.
    referrer_bonus_kobo           bigint CHECK (referrer_bonus_kobo BETWEEN 0 AND 100000000),
    customer_welcome_credit_kobo  bigint CHECK (customer_welcome_credit_kobo BETWEEN 0 AND 100000000),
    first_booking_credit_kobo     bigint CHECK (first_booking_credit_kobo BETWEEN 0 AND 100000000),
    driver_welcome_credit_kobo    bigint CHECK (driver_welcome_credit_kobo BETWEEN 0 AND 100000000),
    driver_commission_bps         int CHECK (driver_commission_bps BETWEEN 0 AND 10000),
    driver_activation_jobs        int CHECK (driver_activation_jobs BETWEEN 1 AND 100),
    driver_window_days            int CHECK (driver_window_days BETWEEN 1 AND 365),
    milestone5_credit_kobo        bigint CHECK (milestone5_credit_kobo BETWEEN 0 AND 100000000),
    milestone10_bonus_kobo        bigint CHECK (milestone10_bonus_kobo BETWEEN 0 AND 100000000),
    headline                      text NOT NULL DEFAULT '' CHECK (length(headline) <= 120),
    body                          text NOT NULL DEFAULT '' CHECK (length(body) <= 512),
    image_asset_ids               text[] NOT NULL DEFAULT '{}',
    image_url                     text NOT NULL DEFAULT '' CHECK (length(image_url) <= 512),
    share_message_template        text NOT NULL DEFAULT '' CHECK (length(share_message_template) <= 280),
    leaderboard_metric            text NOT NULL DEFAULT 'QUALIFIED_REFERRALS' CHECK (leaderboard_metric IN ('QUALIFIED_REFERRALS', 'REWARD_KOBO')),
    leaderboard_size              int NOT NULL DEFAULT 10 CHECK (leaderboard_size BETWEEN 1 AND 50),
    leaderboard_prizes            text NOT NULL DEFAULT '' CHECK (length(leaderboard_prizes) <= 512),
    leaderboard_visibility        text NOT NULL DEFAULT 'HQ_ONLY' CHECK (leaderboard_visibility IN ('PUBLIC', 'HQ_ONLY')),
    requires_terms_acceptance     boolean NOT NULL DEFAULT false,
    terms_version                 int,
    content_sha256                text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
    created_by                    text NOT NULL,
    created_at                    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (campaign_code, config_version),
    FOREIGN KEY (campaign_code, terms_version) REFERENCES referral_campaign_terms (campaign_code, terms_version),
    CHECK (ends_at > starts_at)
);

-- When the campaign actually ran, and with which configuration. A reward is
-- matched to the period that contains the moment it was earned, so a job
-- finished during the campaign but paid out later still earns campaign terms.
CREATE TABLE IF NOT EXISTS referral_campaign_periods (
    id              bigserial PRIMARY KEY,
    campaign_code   text NOT NULL,
    config_version  int NOT NULL,
    started_at      timestamptz NOT NULL,
    ended_at        timestamptz CHECK (ended_at IS NULL OR ended_at >= started_at),
    FOREIGN KEY (campaign_code, config_version) REFERENCES referral_campaign_versions (campaign_code, config_version)
);
CREATE UNIQUE INDEX IF NOT EXISTS referral_campaign_periods_open ON referral_campaign_periods (campaign_code) WHERE ended_at IS NULL;
CREATE INDEX IF NOT EXISTS referral_campaign_periods_time ON referral_campaign_periods (started_at, ended_at);

CREATE TABLE IF NOT EXISTS referral_campaign_events (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_code     text NOT NULL REFERENCES referral_campaigns (code),
    event_type        text NOT NULL CHECK (event_type ~ '^[A-Z][A-Z0-9_]{0,63}$'),
    campaign_version  bigint NOT NULL CHECK (campaign_version > 0),
    config_version    int NOT NULL CHECK (config_version > 0),
    performed_by      text NOT NULL,
    reason            text NOT NULL DEFAULT '',
    created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS referral_campaign_events_campaign ON referral_campaign_events (campaign_code, created_at DESC);

CREATE TABLE IF NOT EXISTS referral_campaign_terms_acceptances (
    campaign_code  text NOT NULL,
    terms_version  int NOT NULL,
    actor_type     text NOT NULL CHECK (actor_type IN ('customer', 'hauling', 'dispatch', 'taxi')),
    actor_id       text NOT NULL,
    person_id      text NOT NULL REFERENCES referral_persons (id),
    accepted_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (campaign_code, terms_version, actor_type, actor_id),
    FOREIGN KEY (campaign_code, terms_version) REFERENCES referral_campaign_terms (campaign_code, terms_version)
);
CREATE INDEX IF NOT EXISTS referral_campaign_terms_acceptances_person ON referral_campaign_terms_acceptances (campaign_code, terms_version, person_id);

-- Which campaign configuration priced a reward. Reversals carry the campaign
-- of the reward they take back, so budget spent is always the net figure.
ALTER TABLE reward_ledger ADD COLUMN IF NOT EXISTS campaign_code text REFERENCES referral_campaigns (code);
ALTER TABLE reward_ledger ADD COLUMN IF NOT EXISTS campaign_config_version int;
ALTER TABLE reward_ledger DROP CONSTRAINT IF EXISTS reward_ledger_campaign_pair;
ALTER TABLE reward_ledger ADD CONSTRAINT reward_ledger_campaign_pair CHECK ((campaign_code IS NULL) = (campaign_config_version IS NULL));
CREATE INDEX IF NOT EXISTS reward_ledger_campaign_idx ON reward_ledger (campaign_code) WHERE campaign_code IS NOT NULL;

-- Immutability. Row triggers only: TRUNCATE stays available to disposable
-- test databases, and no application path ever truncates.
CREATE OR REPLACE FUNCTION referral_campaign_reject_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END $$;

CREATE OR REPLACE FUNCTION referral_campaign_period_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'referral_campaign_periods is append-only';
    END IF;
    IF OLD.ended_at IS NOT NULL OR NEW.ended_at IS NULL
       OR NEW.id <> OLD.id OR NEW.campaign_code <> OLD.campaign_code
       OR NEW.config_version <> OLD.config_version OR NEW.started_at <> OLD.started_at THEN
        RAISE EXCEPTION 'a campaign period can only be closed, once';
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS referral_campaign_versions_immutable ON referral_campaign_versions;
CREATE TRIGGER referral_campaign_versions_immutable BEFORE UPDATE OR DELETE ON referral_campaign_versions
    FOR EACH ROW EXECUTE FUNCTION referral_campaign_reject_mutation();
DROP TRIGGER IF EXISTS referral_campaign_terms_immutable ON referral_campaign_terms;
CREATE TRIGGER referral_campaign_terms_immutable BEFORE UPDATE OR DELETE ON referral_campaign_terms
    FOR EACH ROW EXECUTE FUNCTION referral_campaign_reject_mutation();
DROP TRIGGER IF EXISTS referral_campaign_events_immutable ON referral_campaign_events;
CREATE TRIGGER referral_campaign_events_immutable BEFORE UPDATE OR DELETE ON referral_campaign_events
    FOR EACH ROW EXECUTE FUNCTION referral_campaign_reject_mutation();
DROP TRIGGER IF EXISTS referral_campaign_terms_acceptances_immutable ON referral_campaign_terms_acceptances;
CREATE TRIGGER referral_campaign_terms_acceptances_immutable BEFORE UPDATE OR DELETE ON referral_campaign_terms_acceptances
    FOR EACH ROW EXECUTE FUNCTION referral_campaign_reject_mutation();
DROP TRIGGER IF EXISTS referral_campaign_periods_guard ON referral_campaign_periods;
CREATE TRIGGER referral_campaign_periods_guard BEFORE UPDATE OR DELETE ON referral_campaign_periods
    FOR EACH ROW EXECUTE FUNCTION referral_campaign_period_guard();

-- Market (state) names are compared as keys: trimmed, lower-cased, inner
-- whitespace collapsed to '-'. "Cross River" and "cross-river" are one market.
CREATE OR REPLACE FUNCTION referral_market_key(value text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT lower(regexp_replace(btrim(COALESCE(value, '')), '\s+', '-', 'g'))
$$;

CREATE OR REPLACE FUNCTION referral_utc_text(value timestamptz) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT to_char(value AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
$$;

-- The campaign leaderboard, computed from existing programme data over the
-- campaign's actual running periods with its live configuration. One
-- definition serves the app and the administrative projection.
CREATE OR REPLACE FUNCTION referral_campaign_leaderboard(p_code text)
RETURNS TABLE (rank bigint, person_id text, metric bigint, reached_at timestamptz)
LANGUAGE sql STABLE AS $$
WITH c AS (
    SELECT c.code, v.audience, v.markets, v.leaderboard_metric, v.leaderboard_size,
           v.requires_terms_acceptance, v.terms_version
    FROM referral_campaigns c
    JOIN referral_campaign_versions v ON v.campaign_code = c.code AND v.config_version = c.live_config_version
    WHERE c.code = p_code
),
qualified AS (
    SELECT r.referrer_person_id AS person_id, count(DISTINCT r.id)::bigint AS metric, min(t.qualified_at) AS reached_at
    FROM c
    JOIN referral_tracks t ON t.status IN ('qualified', 'expired') AND t.qualified_at IS NOT NULL
        AND (c.audience = 'BOTH' OR (c.audience = 'CUSTOMER' AND t.model = 'customer') OR (c.audience = 'DRIVER' AND t.model = 'provider'))
    JOIN referrals r ON r.id = t.referral_id AND r.status <> 'disqualified'
    JOIN referral_persons rp ON rp.id = r.referred_person_id
    LEFT JOIN referral_actors ra ON ra.actor_type = rp.home_actor_type AND ra.actor_id = rp.home_actor_id
    WHERE c.leaderboard_metric = 'QUALIFIED_REFERRALS'
      AND EXISTS (SELECT 1 FROM referral_campaign_periods p WHERE p.campaign_code = c.code
                  AND t.qualified_at >= p.started_at AND (p.ended_at IS NULL OR t.qualified_at < p.ended_at))
      AND (cardinality(c.markets) = 0 OR referral_market_key(ra.location_state) = ANY (c.markets))
    GROUP BY r.referrer_person_id
),
earned AS (
    SELECT rl.person_id, sum(rl.amount_kobo)::bigint AS metric, min(rl.created_at) AS reached_at
    FROM c
    JOIN reward_ledger rl ON rl.campaign_code = c.code AND rl.status <> 'rejected'
    LEFT JOIN reward_ledger o ON o.id = rl.reverses_reward_id
    WHERE c.leaderboard_metric = 'REWARD_KOBO'
      AND COALESCE(o.reward_type, rl.reward_type) IN ('customer_referral_bonus', 'provider_commission', 'milestone_free_delivery', 'milestone_bonus')
    GROUP BY rl.person_id
),
merged AS (
    SELECT * FROM qualified UNION ALL SELECT * FROM earned
),
eligible AS (
    SELECT m.* FROM merged m, c
    WHERE m.metric > 0
      AND (NOT c.requires_terms_acceptance OR EXISTS (
          SELECT 1 FROM referral_campaign_terms_acceptances a
          WHERE a.campaign_code = c.code AND a.terms_version = c.terms_version AND a.person_id = m.person_id))
)
SELECT row_number() OVER (ORDER BY e.metric DESC, e.reached_at ASC, e.person_id ASC) AS rank, e.person_id, e.metric, e.reached_at
FROM eligible e
ORDER BY rank
LIMIT (SELECT leaderboard_size FROM c)
$$;

-- Privacy-minimized administrative projections (codes, states, amounts,
-- counts, UTC timestamps and content digests; free text only as the label).
CREATE OR REPLACE VIEW referral_campaign_overview AS
SELECT c.code AS id, c.programme_id, c.status, c.version, c.created_at, c.updated_at,
       v.name AS label, v.audience,
       CASE WHEN cardinality(v.markets) = 0 THEN 'ALL' ELSE array_to_string(v.markets, '/') END AS markets,
       referral_utc_text(v.starts_at) AS starts_at, referral_utc_text(v.ends_at) AS ends_at,
       referral_utc_text(c.activated_at) AS activated_at, referral_utc_text(c.ended_at) AS ended_at,
       referral_utc_text(c.budget_exhausted_at) AS budget_exhausted_at,
       v.leaderboard_metric, v.leaderboard_visibility, v.requires_terms_acceptance,
       v.content_sha256, t.content_sha256 AS terms_sha256, d.content_sha256 AS draft_content_sha256,
       c.budget_kobo AS budget_minor, s.spent AS spent_minor, GREATEST(c.budget_kobo - s.spent, 0) AS remaining_minor,
       c.live_config_version, c.current_config_version, v.terms_version, v.leaderboard_size,
       v.referrer_bonus_kobo, v.customer_welcome_credit_kobo, v.first_booking_credit_kobo, v.driver_welcome_credit_kobo,
       v.driver_commission_bps, v.driver_activation_jobs, v.driver_window_days, v.milestone5_credit_kobo, v.milestone10_bonus_kobo,
       perf.referrals_attributed, perf.referrals_qualified, s.rewards_count, acc.terms_acceptances
FROM referral_campaigns c
JOIN referral_campaign_versions v ON v.campaign_code = c.code AND v.config_version = COALESCE(c.live_config_version, c.current_config_version)
JOIN referral_campaign_versions d ON d.campaign_code = c.code AND d.config_version = c.current_config_version
LEFT JOIN referral_campaign_terms t ON t.campaign_code = c.code AND t.terms_version = v.terms_version
LEFT JOIN LATERAL (
    SELECT COALESCE(sum(r.amount_kobo) FILTER (WHERE r.status <> 'rejected'), 0)::bigint AS spent,
           count(*) FILTER (WHERE r.amount_kobo > 0 AND r.status <> 'rejected')::bigint AS rewards_count
    FROM reward_ledger r WHERE r.campaign_code = c.code
) s ON true
LEFT JOIN LATERAL (
    SELECT count(DISTINCT x.person_id)::bigint AS terms_acceptances
    FROM referral_campaign_terms_acceptances x
    WHERE x.campaign_code = c.code AND x.terms_version = v.terms_version
) acc ON true
LEFT JOIN LATERAL (
    SELECT count(*) FILTER (WHERE f.attributed_in)::bigint AS referrals_attributed,
           count(*) FILTER (WHERE f.qualified_in)::bigint AS referrals_qualified
    FROM (
        SELECT EXISTS (SELECT 1 FROM referral_campaign_periods p WHERE p.campaign_code = c.code
                       AND r.attributed_at >= p.started_at AND (p.ended_at IS NULL OR r.attributed_at < p.ended_at)) AS attributed_in,
               (tr.status IN ('qualified', 'expired') AND EXISTS (SELECT 1 FROM referral_campaign_periods p WHERE p.campaign_code = c.code
                       AND tr.qualified_at >= p.started_at AND (p.ended_at IS NULL OR tr.qualified_at < p.ended_at))) IS TRUE AS qualified_in
        FROM referrals r
        JOIN referral_persons rp ON rp.id = r.referred_person_id
        LEFT JOIN referral_actors ra ON ra.actor_type = rp.home_actor_type AND ra.actor_id = rp.home_actor_id
        LEFT JOIN referral_tracks tr ON tr.referral_id = r.id
            AND tr.model = CASE WHEN rp.home_actor_type = 'customer' THEN 'customer' ELSE 'provider' END
        WHERE r.status <> 'disqualified'
          AND (v.audience = 'BOTH' OR (v.audience = 'CUSTOMER') = (rp.home_actor_type = 'customer'))
          AND (cardinality(v.markets) = 0 OR referral_market_key(ra.location_state) = ANY (v.markets))
    ) f
) perf ON true;

CREATE OR REPLACE VIEW referral_programme_overview AS
SELECT pr.id, pr.status, pr.version, pr.created_at, pr.updated_at,
       (SELECT count(*) FROM referral_campaigns c WHERE c.programme_id = pr.id)::bigint AS campaigns_total,
       (SELECT count(*) FROM referral_campaigns c WHERE c.programme_id = pr.id AND c.status = 'ACTIVE')::bigint AS campaigns_active,
       (SELECT count(*) FROM referral_campaigns c WHERE c.programme_id = pr.id AND c.status = 'SCHEDULED')::bigint AS campaigns_scheduled,
       (SELECT count(*) FROM referral_campaigns c WHERE c.programme_id = pr.id AND c.status = 'PAUSED')::bigint AS campaigns_paused
FROM referral_programmes pr;
