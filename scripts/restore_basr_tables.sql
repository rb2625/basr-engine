-- ============================================================================
-- BASR table restore (Sep 2026)
--
-- What happened: BASR and SENTINEL share one Supabase project. SENTINEL's
-- fix_schema.sql dropped BASR's `classifications` and `alerts` tables and
-- recreated them with SENTINEL columns (incident_id, incident_type, ...),
-- wiping BASR's classification rows. BASR's dashboard then failed with
-- "column classifications.raw_doc_id does not exist".
--
-- This script:
--   1. Renames SENTINEL's tables to sentinel_classifications /
--      sentinel_alerts so their data is preserved and the two products
--      never collide again.
--   2. Recreates BASR's `classifications` and `alerts` tables exactly as
--      defined in basr/schema.sql (idempotent - safe to re-run).
--
-- Run the whole file in the Supabase SQL editor.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Move SENTINEL tables out of the shared names (only if they are the
--    SENTINEL variant - i.e. they have incident_id and NOT raw_doc_id).
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'classifications' AND column_name = 'incident_id'
    ) AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'classifications' AND column_name = 'raw_doc_id'
    ) THEN
        ALTER TABLE classifications RENAME TO sentinel_classifications;
        RAISE NOTICE 'Renamed classifications -> sentinel_classifications';
    END IF;

    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'alerts' AND column_name = 'incident_id'
    ) AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'alerts' AND column_name = 'time_series_id'
    ) THEN
        ALTER TABLE alerts RENAME TO sentinel_alerts;
        RAISE NOTICE 'Renamed alerts -> sentinel_alerts';
    END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- 2. Recreate BASR classifications (from basr/schema.sql, verbatim).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS classifications (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    raw_doc_id      BIGINT NOT NULL REFERENCES raw_docs(id) ON DELETE CASCADE,
    -- sentiment
    sentiment_score NUMERIC(4,3),          -- -1.0 .. 1.0
    sentiment_label TEXT,                  -- 'positive' | 'negative' | 'neutral' | 'mixed'
    emotion         TEXT,                  -- e.g. 'anger' | 'joy' | 'fear' | 'trust' ...
    sarcasm         BOOLEAN,
    -- economic signal taxonomy (BASR v1 lineage)
    signal_type     TEXT,                  -- 'stress' | 'closure' | 'opportunity' | 'neutral'
    sector          TEXT,                  -- 'F&B' | 'Real Estate' | 'Tech' | ...
    intensity_score SMALLINT CHECK (intensity_score BETWEEN 1 AND 5),
    confidence      NUMERIC(4,3),
    -- provenance
    model_version   TEXT NOT NULL,         -- 'groq-llama-3.3-70b-v1' | 'camembert-ar-sent-v1' ...
    raw             JSONB NOT NULL DEFAULT '{}'::jsonb,  -- full model output for audit
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_classifications_doc ON classifications (raw_doc_id);
CREATE INDEX IF NOT EXISTS idx_classifications_signal ON classifications (signal_type, intensity_score);
CREATE INDEX IF NOT EXISTS idx_classifications_sentiment ON classifications (sentiment_label);

-- One classification per document (idempotent re-runs).
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'classifications_doc_unique'
    ) THEN
        ALTER TABLE classifications
            ADD CONSTRAINT classifications_doc_unique UNIQUE (raw_doc_id);
    END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- 3. Recreate BASR alerts (from basr/schema.sql, verbatim).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS alerts (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    time_series_id  BIGINT REFERENCES time_series(id) ON DELETE SET NULL,
    title           TEXT NOT NULL,
    severity        TEXT NOT NULL CHECK (severity IN ('low', 'medium', 'high', 'critical')),
    status          TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'acknowledged', 'dismissed', 'promoted')),
    evidence        JSONB NOT NULL DEFAULT '[]'::jsonb,   -- top raw_doc ids + snippets
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at     TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_alerts_status ON alerts (status, created_at DESC);

-- Delivery tracking columns (idempotent).
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'alerts' AND column_name = 'channel'
    ) THEN
        ALTER TABLE alerts
            ADD COLUMN channel TEXT,
            ADD COLUMN delivery_status TEXT NOT NULL DEFAULT 'pending'
                CHECK (delivery_status IN ('pending', 'sent', 'failed', 'skipped')),
            ADD COLUMN delivered_at TIMESTAMPTZ;
    END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- 4. Sanity check - shows what is now in place.
-- ----------------------------------------------------------------------------
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public'
  AND table_name IN ('classifications', 'alerts', 'sentinel_classifications',
                     'sentinel_alerts', 'raw_docs', 'time_series')
ORDER BY table_name;
