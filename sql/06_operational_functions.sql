BEGIN;

-- =====================================================
-- A) Terminology review operational functions
-- =====================================================

CREATE OR REPLACE FUNCTION fn_term_review_approve(
    p_task_id BIGINT,
    p_reviewer TEXT,
    p_concept_id UUID,
    p_mapping_type mapping_type,
    p_confidence NUMERIC
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_source_code_id BIGINT;
    v_map_id BIGINT;
    v_old_status map_status;
    v_old_concept UUID;
BEGIN
    SELECT source_code_id, current_map_id
    INTO v_source_code_id, v_map_id
    FROM term_review_task
    WHERE task_id = p_task_id
      AND task_status = 'open'
    FOR UPDATE;

    IF v_source_code_id IS NULL THEN
        RAISE EXCEPTION 'term review task % not found or not open', p_task_id;
    END IF;

    IF v_map_id IS NULL THEN
        INSERT INTO term_map (source_code_id, concept_id, mapping_type, confidence, status, map_rule, reviewed_by, reviewed_at)
        VALUES (v_source_code_id, p_concept_id, p_mapping_type, p_confidence, 'manual_mapped', 'manual_review', p_reviewer, NOW())
        RETURNING map_id INTO v_map_id;
    ELSE
        SELECT status, concept_id INTO v_old_status, v_old_concept FROM term_map WHERE map_id = v_map_id;

        UPDATE term_map
        SET concept_id = p_concept_id,
            mapping_type = p_mapping_type,
            confidence = p_confidence,
            status = 'manual_mapped',
            reviewed_by = p_reviewer,
            reviewed_at = NOW(),
            updated_at = NOW()
        WHERE map_id = v_map_id;

        INSERT INTO term_map_audit (map_id, old_status, new_status, old_concept_id, new_concept_id, reason, changed_by)
        VALUES (v_map_id, v_old_status, 'manual_mapped', v_old_concept, p_concept_id, 'approved by reviewer', p_reviewer);
    END IF;

    UPDATE term_review_task
    SET current_map_id = v_map_id,
        proposed_concept_id = p_concept_id,
        proposed_mapping_type = p_mapping_type,
        proposed_confidence = p_confidence,
        task_status = 'closed',
        closed_at = NOW(),
        resolution = 'approved'
    WHERE task_id = p_task_id;

    INSERT INTO term_review_action_audit (task_id, action_type, action_by, detail)
    VALUES (p_task_id, 'approve', p_reviewer, jsonb_build_object('concept_id', p_concept_id, 'mapping_type', p_mapping_type::text, 'confidence', p_confidence));
END;
$$;


CREATE OR REPLACE FUNCTION fn_term_review_reject(
    p_task_id BIGINT,
    p_reviewer TEXT,
    p_note TEXT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_map_id BIGINT;
    v_old_status map_status;
BEGIN
    SELECT current_map_id INTO v_map_id
    FROM term_review_task
    WHERE task_id = p_task_id
      AND task_status = 'open'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'term review task % not found or not open', p_task_id;
    END IF;

    IF v_map_id IS NOT NULL THEN
        SELECT status INTO v_old_status FROM term_map WHERE map_id = v_map_id;

        UPDATE term_map
        SET status = 'rejected',
            reviewed_by = p_reviewer,
            reviewed_at = NOW(),
            updated_at = NOW()
        WHERE map_id = v_map_id;

        INSERT INTO term_map_audit (map_id, old_status, new_status, reason, changed_by)
        VALUES (v_map_id, v_old_status, 'rejected', COALESCE(p_note, 'rejected by reviewer'), p_reviewer);
    END IF;

    UPDATE term_review_task
    SET task_status = 'closed',
        closed_at = NOW(),
        resolution = 'rejected',
        note = p_note
    WHERE task_id = p_task_id;

    INSERT INTO term_review_action_audit (task_id, action_type, action_by, detail)
    VALUES (p_task_id, 'reject', p_reviewer, jsonb_build_object('note', p_note));
END;
$$;

-- =====================================================
-- B) EMPI review operational functions
-- =====================================================

CREATE OR REPLACE FUNCTION fn_empi_review_link(
    p_task_id BIGINT,
    p_reviewer TEXT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_stg_id BIGINT;
    v_person_id UUID;
    v_score NUMERIC;
    v_spi RECORD;
BEGIN
    SELECT stg_id, candidate_person_id, suggested_score
    INTO v_stg_id, v_person_id, v_score
    FROM empi_review_task
    WHERE task_id = p_task_id
      AND task_status = 'open'
    FOR UPDATE;

    IF v_stg_id IS NULL OR v_person_id IS NULL THEN
        RAISE EXCEPTION 'empi review task % invalid or not open', p_task_id;
    END IF;

    SELECT * INTO v_spi FROM stg_patient_identity WHERE stg_id = v_stg_id;

    INSERT INTO empi_link_candidate (stg_id, candidate_person_id, score, decision, reason, reviewed_by, reviewed_at)
    VALUES (v_stg_id, v_person_id, COALESCE(v_score, 0.75), 'approved', 'manual review approve', p_reviewer, NOW());

    INSERT INTO person_identity (person_id, source_system, source_patient_id, id_type, id_value, confidence, is_primary)
    VALUES (v_person_id, v_spi.source_system, v_spi.source_patient_id, v_spi.id_type, v_spi.id_value, COALESCE(v_score, 0.75), FALSE)
    ON CONFLICT (source_system, source_patient_id, id_type, id_value)
    DO NOTHING;

    UPDATE empi_review_task
    SET task_status = 'closed',
        closed_at = NOW(),
        resolution = 'link_existing',
        resolution_note = 'linked by reviewer',
        assigned_to = COALESCE(assigned_to, p_reviewer)
    WHERE task_id = p_task_id;

    INSERT INTO empi_review_action_audit (task_id, action_type, action_by, detail)
    VALUES (p_task_id, 'approve_link', p_reviewer, jsonb_build_object('person_id', v_person_id));
END;
$$;


CREATE OR REPLACE FUNCTION fn_empi_review_create_person(
    p_task_id BIGINT,
    p_reviewer TEXT
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_stg_id BIGINT;
    v_spi RECORD;
    v_new_person_id UUID := gen_random_uuid();
BEGIN
    SELECT stg_id INTO v_stg_id
    FROM empi_review_task
    WHERE task_id = p_task_id
      AND task_status = 'open'
    FOR UPDATE;

    IF v_stg_id IS NULL THEN
        RAISE EXCEPTION 'empi review task % invalid or not open', p_task_id;
    END IF;

    SELECT * INTO v_spi FROM stg_patient_identity WHERE stg_id = v_stg_id;

    INSERT INTO person_master (person_id) VALUES (v_new_person_id);

    INSERT INTO person_identity (person_id, source_system, source_patient_id, id_type, id_value, confidence, is_primary)
    VALUES (v_new_person_id, v_spi.source_system, v_spi.source_patient_id, v_spi.id_type, v_spi.id_value, 0.80, TRUE)
    ON CONFLICT (source_system, source_patient_id, id_type, id_value)
    DO NOTHING;

    INSERT INTO person_demographic (person_id, full_name, full_name_pinyin, gender, birth_date, phone, address, source_of_truth)
    VALUES (v_new_person_id, v_spi.patient_name, v_spi.patient_name_pinyin, v_spi.gender, v_spi.birth_date, v_spi.phone, v_spi.address, v_spi.source_system)
    ON CONFLICT (person_id)
    DO UPDATE SET
        full_name = EXCLUDED.full_name,
        full_name_pinyin = EXCLUDED.full_name_pinyin,
        gender = EXCLUDED.gender,
        birth_date = EXCLUDED.birth_date,
        phone = EXCLUDED.phone,
        address = EXCLUDED.address,
        source_of_truth = EXCLUDED.source_of_truth,
        updated_at = NOW();

    INSERT INTO empi_link_candidate (stg_id, candidate_person_id, score, decision, reason, reviewed_by, reviewed_at)
    VALUES (v_stg_id, v_new_person_id, 0.80, 'approved', 'manual create person', p_reviewer, NOW());

    UPDATE empi_review_task
    SET task_status = 'closed',
        closed_at = NOW(),
        resolution = 'create_new',
        resolution_note = 'new person created by reviewer',
        assigned_to = COALESCE(assigned_to, p_reviewer)
    WHERE task_id = p_task_id;

    INSERT INTO empi_review_action_audit (task_id, action_type, action_by, detail)
    VALUES (p_task_id, 'create_person', p_reviewer, jsonb_build_object('person_id', v_new_person_id));

    RETURN v_new_person_id;
END;
$$;

-- =====================================================
-- C) DQ execution helper
-- =====================================================

CREATE OR REPLACE FUNCTION fn_run_dq_rules()
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_rule RECORD;
    v_failed BIGINT;
BEGIN
    FOR v_rule IN
        SELECT rule_id, rule_name, check_sql
        FROM dq_rule
        WHERE enabled = TRUE
        ORDER BY rule_id
    LOOP
        EXECUTE format('SELECT x.failed_count FROM (%s) x', v_rule.check_sql) INTO v_failed;

        INSERT INTO dq_result (rule_id, failed_count, status)
        VALUES (v_rule.rule_id, COALESCE(v_failed, 0), CASE WHEN COALESCE(v_failed, 0) = 0 THEN 'pass' ELSE 'fail' END);
    END LOOP;
END;
$$;

COMMIT;
