BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- =========================
-- 0) Shared enums
-- =========================
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'map_status') THEN
        CREATE TYPE map_status AS ENUM ('auto_mapped', 'manual_mapped', 'rejected', 'unresolved');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'mapping_type') THEN
        CREATE TYPE mapping_type AS ENUM ('exact', 'narrow', 'broad', 'related');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'identity_type') THEN
        CREATE TYPE identity_type AS ENUM ('national_id', 'passport', 'insurance_id', 'hospital_mrn', 'phone', 'other');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'encounter_type') THEN
        CREATE TYPE encounter_type AS ENUM ('outpatient', 'emergency', 'inpatient', 'telemedicine', 'followup');
    END IF;
END$$;

-- =========================
-- 1) Staging (immutable raw)
-- =========================
CREATE TABLE IF NOT EXISTS stg_patient_identity (
    stg_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    id_type identity_type NOT NULL,
    id_value TEXT NOT NULL,
    patient_name TEXT,
    patient_name_pinyin TEXT,
    gender TEXT,
    birth_date DATE,
    phone TEXT,
    address TEXT,
    ingest_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    payload JSONB NOT NULL DEFAULT '{}'::JSONB
);

CREATE TABLE IF NOT EXISTS stg_encounter (
    stg_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    source_encounter_id TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    encounter_class encounter_type NOT NULL,
    admit_time TIMESTAMPTZ,
    discharge_time TIMESTAMPTZ,
    department TEXT,
    attending_physician TEXT,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB,
    ingest_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_system, source_encounter_id)
);

CREATE TABLE IF NOT EXISTS stg_diagnosis (
    stg_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    source_encounter_id TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    diag_local_code TEXT,
    diag_local_name TEXT NOT NULL,
    diag_time TIMESTAMPTZ NOT NULL,
    clinician TEXT,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB
);

CREATE TABLE IF NOT EXISTS stg_lab_result (
    stg_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    source_encounter_id TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    lab_local_code TEXT,
    lab_local_name TEXT NOT NULL,
    result_value NUMERIC,
    result_text TEXT,
    unit TEXT,
    specimen_time TIMESTAMPTZ,
    result_time TIMESTAMPTZ NOT NULL,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB
);

CREATE TABLE IF NOT EXISTS stg_medication_order (
    stg_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    source_encounter_id TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    med_local_code TEXT,
    med_local_name TEXT NOT NULL,
    dose TEXT,
    route TEXT,
    frequency TEXT,
    order_time TIMESTAMPTZ NOT NULL,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB
);

-- =========================
-- 2) Terminology
-- =========================
CREATE TABLE IF NOT EXISTS term_standard_concept (
    concept_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    terminology TEXT NOT NULL,
    standard_code TEXT NOT NULL,
    standard_name TEXT NOT NULL,
    domain TEXT NOT NULL,
    parent_code TEXT,
    version_tag TEXT NOT NULL,
    valid_from DATE NOT NULL,
    valid_to DATE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (terminology, standard_code, version_tag)
);

CREATE INDEX IF NOT EXISTS idx_term_standard_lookup
    ON term_standard_concept (terminology, standard_code, is_active);

CREATE TABLE IF NOT EXISTS term_source_code (
    source_code_id BIGSERIAL PRIMARY KEY,
    source_system TEXT NOT NULL,
    domain TEXT NOT NULL,
    local_code TEXT,
    local_name TEXT NOT NULL,
    normalized_name TEXT GENERATED ALWAYS AS (regexp_replace(lower(local_name), '\\s+', ' ', 'g')) STORED,
    first_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_system, domain, COALESCE(local_code, ''), local_name)
);

CREATE TABLE IF NOT EXISTS term_map (
    map_id BIGSERIAL PRIMARY KEY,
    source_code_id BIGINT NOT NULL REFERENCES term_source_code(source_code_id),
    concept_id UUID REFERENCES term_standard_concept(concept_id),
    mapping_type mapping_type,
    confidence NUMERIC(5,4) NOT NULL DEFAULT 0,
    status map_status NOT NULL DEFAULT 'unresolved',
    map_rule TEXT,
    reviewed_by TEXT,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_code_id)
);

CREATE TABLE IF NOT EXISTS term_map_audit (
    audit_id BIGSERIAL PRIMARY KEY,
    map_id BIGINT NOT NULL REFERENCES term_map(map_id),
    old_status map_status,
    new_status map_status NOT NULL,
    old_concept_id UUID,
    new_concept_id UUID,
    reason TEXT,
    changed_by TEXT NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =========================
-- 3) EMPI
-- =========================
CREATE TABLE IF NOT EXISTS person_master (
    person_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    status TEXT NOT NULL DEFAULT 'active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS person_demographic (
    person_id UUID PRIMARY KEY REFERENCES person_master(person_id),
    full_name TEXT,
    full_name_pinyin TEXT,
    gender TEXT,
    birth_date DATE,
    phone TEXT,
    address TEXT,
    source_of_truth TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS person_identity (
    identity_id BIGSERIAL PRIMARY KEY,
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    source_system TEXT NOT NULL,
    source_patient_id TEXT NOT NULL,
    id_type identity_type NOT NULL,
    id_value TEXT NOT NULL,
    confidence NUMERIC(5,4) NOT NULL DEFAULT 1.0,
    is_primary BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_system, source_patient_id, id_type, id_value)
);

CREATE INDEX IF NOT EXISTS idx_person_identity_value
    ON person_identity (id_type, id_value);

CREATE TABLE IF NOT EXISTS empi_link_candidate (
    candidate_id BIGSERIAL PRIMARY KEY,
    stg_id BIGINT NOT NULL REFERENCES stg_patient_identity(stg_id),
    candidate_person_id UUID NOT NULL REFERENCES person_master(person_id),
    score NUMERIC(5,4) NOT NULL,
    decision TEXT NOT NULL DEFAULT 'pending',
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    reviewed_by TEXT,
    reviewed_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS empi_merge_audit (
    merge_id BIGSERIAL PRIMARY KEY,
    winner_person_id UUID NOT NULL REFERENCES person_master(person_id),
    loser_person_id UUID NOT NULL REFERENCES person_master(person_id),
    merged_by TEXT NOT NULL,
    merged_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    reason TEXT
);

-- =========================
-- 4) Canonical Encounter/Event
-- =========================
CREATE TABLE IF NOT EXISTS encounter (
    encounter_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    source_system TEXT NOT NULL,
    source_encounter_id TEXT NOT NULL,
    encounter_class encounter_type NOT NULL,
    admit_time TIMESTAMPTZ,
    discharge_time TIMESTAMPTZ,
    department TEXT,
    attending_physician TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_system, source_encounter_id)
);

CREATE INDEX IF NOT EXISTS idx_encounter_person_time
    ON encounter (person_id, admit_time);

CREATE TABLE IF NOT EXISTS clinical_event (
    event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    encounter_id UUID NOT NULL REFERENCES encounter(encounter_id),
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    event_type TEXT NOT NULL,
    event_time TIMESTAMPTZ NOT NULL,
    source_system TEXT NOT NULL,
    source_record_key TEXT NOT NULL,
    performer TEXT,
    location TEXT,
    concept_id UUID REFERENCES term_standard_concept(concept_id),
    value_num NUMERIC,
    value_text TEXT,
    unit TEXT,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_system, source_record_key, event_type)
);

CREATE INDEX IF NOT EXISTS idx_clinical_event_person_time
    ON clinical_event (person_id, event_time);

CREATE INDEX IF NOT EXISTS idx_clinical_event_concept
    ON clinical_event (concept_id);

-- =========================
-- 5) Knowledge Graph
-- =========================
CREATE TABLE IF NOT EXISTS kg_node (
    node_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    node_type TEXT NOT NULL,
    node_key TEXT NOT NULL,
    node_label TEXT NOT NULL,
    concept_id UUID,
    attrs JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (node_type, node_key)
);

CREATE TABLE IF NOT EXISTS kg_edge (
    edge_id BIGSERIAL PRIMARY KEY,
    src_node_id UUID NOT NULL REFERENCES kg_node(node_id),
    dst_node_id UUID NOT NULL REFERENCES kg_node(node_id),
    relation_type TEXT NOT NULL,
    encounter_id UUID REFERENCES encounter(encounter_id),
    evidence_event_id UUID REFERENCES clinical_event(event_id),
    valid_time TIMESTAMPTZ,
    confidence NUMERIC(5,4) NOT NULL DEFAULT 1.0,
    source_system TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_kg_edge_relation
    ON kg_edge (relation_type, valid_time);

-- =========================
-- 6) Feature Store
-- =========================
CREATE TABLE IF NOT EXISTS feature_registry (
    feature_id BIGSERIAL PRIMARY KEY,
    feature_name TEXT NOT NULL UNIQUE,
    entity_type TEXT NOT NULL,
    data_type TEXT NOT NULL,
    description TEXT NOT NULL,
    transform_sql TEXT NOT NULL,
    owner_team TEXT NOT NULL,
    version_tag TEXT NOT NULL,
    is_online BOOLEAN NOT NULL DEFAULT TRUE,
    is_offline BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS feature_job_run (
    job_run_id BIGSERIAL PRIMARY KEY,
    job_name TEXT NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at TIMESTAMPTZ,
    status TEXT NOT NULL,
    row_count BIGINT,
    error_text TEXT
);

CREATE TABLE IF NOT EXISTS feature_snapshot_offline (
    snapshot_id BIGSERIAL PRIMARY KEY,
    feature_name TEXT NOT NULL REFERENCES feature_registry(feature_name),
    entity_id UUID NOT NULL,
    event_time TIMESTAMPTZ NOT NULL,
    feature_value_num NUMERIC,
    feature_value_text TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_feature_offline_lookup
    ON feature_snapshot_offline (feature_name, entity_id, event_time DESC);

CREATE TABLE IF NOT EXISTS feature_online_current (
    feature_name TEXT NOT NULL REFERENCES feature_registry(feature_name),
    entity_id UUID NOT NULL,
    as_of_time TIMESTAMPTZ NOT NULL,
    feature_value_num NUMERIC,
    feature_value_text TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (feature_name, entity_id)
);

-- =========================
-- 7) Governance / lineage / access logs
-- =========================
CREATE TABLE IF NOT EXISTS data_lineage (
    lineage_id BIGSERIAL PRIMARY KEY,
    target_table TEXT NOT NULL,
    target_record_key TEXT NOT NULL,
    source_table TEXT NOT NULL,
    source_record_key TEXT NOT NULL,
    transform_step TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS access_audit_log (
    audit_id BIGSERIAL PRIMARY KEY,
    actor TEXT NOT NULL,
    action TEXT NOT NULL,
    object_type TEXT NOT NULL,
    object_id TEXT,
    purpose TEXT,
    event_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    attrs JSONB NOT NULL DEFAULT '{}'::JSONB
);

COMMIT;
