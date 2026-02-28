BEGIN;

-- =====================================================
-- A) EMPI probabilistic scoring + review workflow
-- =====================================================

CREATE TABLE IF NOT EXISTS empi_match_rule (
    rule_id BIGSERIAL PRIMARY KEY,
    rule_name TEXT NOT NULL UNIQUE,
    weight NUMERIC(6,4) NOT NULL,
    description TEXT NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO empi_match_rule (rule_name, weight, description)
VALUES
('name_exact', 0.3500, 'Exact normalized full name match'),
('birth_date_exact', 0.2500, 'Birth date exact match'),
('phone_exact', 0.2000, 'Phone exact match'),
('address_exact', 0.1000, 'Address exact match'),
('name_pinyin_exact', 0.1000, 'Pinyin exact match')
ON CONFLICT (rule_name) DO NOTHING;

CREATE TABLE IF NOT EXISTS empi_match_score (
    score_id BIGSERIAL PRIMARY KEY,
    stg_id BIGINT NOT NULL REFERENCES stg_patient_identity(stg_id),
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    name_score NUMERIC(6,4) NOT NULL DEFAULT 0,
    birth_date_score NUMERIC(6,4) NOT NULL DEFAULT 0,
    phone_score NUMERIC(6,4) NOT NULL DEFAULT 0,
    address_score NUMERIC(6,4) NOT NULL DEFAULT 0,
    pinyin_score NUMERIC(6,4) NOT NULL DEFAULT 0,
    total_score NUMERIC(6,4) NOT NULL,
    threshold_auto_link NUMERIC(6,4) NOT NULL DEFAULT 0.9000,
    threshold_review NUMERIC(6,4) NOT NULL DEFAULT 0.7000,
    decision TEXT NOT NULL,
    scored_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (stg_id, person_id)
);

CREATE INDEX IF NOT EXISTS idx_empi_match_score_total
    ON empi_match_score (total_score DESC, decision);

CREATE TABLE IF NOT EXISTS empi_review_task (
    task_id BIGSERIAL PRIMARY KEY,
    stg_id BIGINT NOT NULL REFERENCES stg_patient_identity(stg_id),
    candidate_person_id UUID REFERENCES person_master(person_id),
    suggested_score NUMERIC(6,4),
    task_status TEXT NOT NULL DEFAULT 'open',
    assigned_to TEXT,
    priority TEXT NOT NULL DEFAULT 'normal',
    opened_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    closed_at TIMESTAMPTZ,
    resolution TEXT,
    resolution_note TEXT,
    UNIQUE (stg_id, candidate_person_id)
);

CREATE TABLE IF NOT EXISTS empi_review_action_audit (
    action_id BIGSERIAL PRIMARY KEY,
    task_id BIGINT NOT NULL REFERENCES empi_review_task(task_id),
    action_type TEXT NOT NULL,
    action_by TEXT NOT NULL,
    action_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    detail JSONB NOT NULL DEFAULT '{}'::JSONB
);

-- Recompute probabilistic scores for all unmatched stage records against existing patients
WITH unmatched AS (
    SELECT spi.*
    FROM stg_patient_identity spi
    LEFT JOIN person_identity pi
      ON pi.source_system = spi.source_system
     AND pi.source_patient_id = spi.source_patient_id
    WHERE pi.identity_id IS NULL
), candidates AS (
    SELECT
        u.stg_id,
        pd.person_id,
        CASE WHEN lower(COALESCE(u.patient_name, '')) = lower(COALESCE(pd.full_name, '')) AND u.patient_name IS NOT NULL THEN 0.35 ELSE 0 END AS name_score,
        CASE WHEN u.birth_date IS NOT NULL AND u.birth_date = pd.birth_date THEN 0.25 ELSE 0 END AS birth_date_score,
        CASE WHEN u.phone IS NOT NULL AND u.phone = pd.phone THEN 0.20 ELSE 0 END AS phone_score,
        CASE WHEN u.address IS NOT NULL AND lower(u.address) = lower(COALESCE(pd.address, '')) THEN 0.10 ELSE 0 END AS address_score,
        CASE WHEN lower(COALESCE(u.patient_name_pinyin, '')) = lower(COALESCE(pd.full_name_pinyin, '')) AND u.patient_name_pinyin IS NOT NULL THEN 0.10 ELSE 0 END AS pinyin_score
    FROM unmatched u
    JOIN person_demographic pd ON TRUE
), scored AS (
    SELECT
        stg_id,
        person_id,
        name_score,
        birth_date_score,
        phone_score,
        address_score,
        pinyin_score,
        (name_score + birth_date_score + phone_score + address_score + pinyin_score)::NUMERIC(6,4) AS total_score
    FROM candidates
)
INSERT INTO empi_match_score
(stg_id, person_id, name_score, birth_date_score, phone_score, address_score, pinyin_score, total_score, decision)
SELECT
    s.stg_id,
    s.person_id,
    s.name_score,
    s.birth_date_score,
    s.phone_score,
    s.address_score,
    s.pinyin_score,
    s.total_score,
    CASE
        WHEN s.total_score >= 0.9000 THEN 'auto_link'
        WHEN s.total_score >= 0.7000 THEN 'manual_review'
        ELSE 'reject'
    END
FROM scored s
ON CONFLICT (stg_id, person_id)
DO UPDATE SET
    name_score = EXCLUDED.name_score,
    birth_date_score = EXCLUDED.birth_date_score,
    phone_score = EXCLUDED.phone_score,
    address_score = EXCLUDED.address_score,
    pinyin_score = EXCLUDED.pinyin_score,
    total_score = EXCLUDED.total_score,
    decision = EXCLUDED.decision,
    scored_at = NOW();

-- Open manual review tasks for mid-score candidates
INSERT INTO empi_review_task (stg_id, candidate_person_id, suggested_score, task_status, priority)
SELECT stg_id, person_id, total_score, 'open',
       CASE WHEN total_score >= 0.80 THEN 'high' ELSE 'normal' END
FROM empi_match_score
WHERE decision = 'manual_review'
ON CONFLICT (stg_id, candidate_person_id)
DO UPDATE SET
    suggested_score = EXCLUDED.suggested_score,
    task_status = 'open',
    priority = EXCLUDED.priority,
    closed_at = NULL,
    resolution = NULL,
    resolution_note = NULL;

-- =====================================================
-- B) Terminology review workbench enhancement
-- =====================================================

CREATE TABLE IF NOT EXISTS term_review_task (
    task_id BIGSERIAL PRIMARY KEY,
    source_code_id BIGINT NOT NULL REFERENCES term_source_code(source_code_id),
    current_map_id BIGINT REFERENCES term_map(map_id),
    proposed_concept_id UUID REFERENCES term_standard_concept(concept_id),
    proposed_mapping_type mapping_type,
    proposed_confidence NUMERIC(5,4),
    status TEXT NOT NULL DEFAULT 'open',
    assigned_to TEXT,
    opened_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    closed_at TIMESTAMPTZ,
    resolution TEXT,
    note TEXT,
    UNIQUE (source_code_id)
);

CREATE TABLE IF NOT EXISTS term_review_action_audit (
    action_id BIGSERIAL PRIMARY KEY,
    task_id BIGINT NOT NULL REFERENCES term_review_task(task_id),
    action_type TEXT NOT NULL,
    action_by TEXT NOT NULL,
    action_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    detail JSONB NOT NULL DEFAULT '{}'::JSONB
);

-- Create tasks for unresolved terms
INSERT INTO term_review_task (source_code_id, current_map_id, status)
SELECT tm.source_code_id, tm.map_id, 'open'
FROM term_map tm
LEFT JOIN term_review_task trt ON trt.source_code_id = tm.source_code_id
WHERE tm.status = 'unresolved'
  AND trt.task_id IS NULL;

-- =====================================================
-- C) Data quality and operational constraints
-- =====================================================

CREATE TABLE IF NOT EXISTS dq_rule (
    rule_id BIGSERIAL PRIMARY KEY,
    rule_name TEXT NOT NULL UNIQUE,
    target_table TEXT NOT NULL,
    severity TEXT NOT NULL,
    check_sql TEXT NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS dq_result (
    result_id BIGSERIAL PRIMARY KEY,
    rule_id BIGINT NOT NULL REFERENCES dq_rule(rule_id),
    run_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    failed_count BIGINT NOT NULL,
    sample_payload JSONB,
    status TEXT NOT NULL
);

INSERT INTO dq_rule (rule_name, target_table, severity, check_sql)
VALUES
('term_map_confidence_range', 'term_map', 'high', 'SELECT COUNT(*) AS failed_count FROM term_map WHERE confidence < 0 OR confidence > 1'),
('event_without_person', 'clinical_event', 'critical', 'SELECT COUNT(*) AS failed_count FROM clinical_event WHERE person_id IS NULL'),
('encounter_time_order', 'encounter', 'high', 'SELECT COUNT(*) AS failed_count FROM encounter WHERE discharge_time IS NOT NULL AND admit_time IS NOT NULL AND discharge_time < admit_time')
ON CONFLICT (rule_name) DO NOTHING;

COMMIT;
