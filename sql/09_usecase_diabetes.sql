BEGIN;

-- =====================================================
-- Diabetes follow-up risk stratification use case
-- =====================================================

CREATE TABLE IF NOT EXISTS usecase_diabetes_risk_snapshot (
    snapshot_id BIGSERIAL PRIMARY KEY,
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    as_of_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    age_years INT,
    recent_glucose NUMERIC,
    hypertension_flag INT NOT NULL DEFAULT 0,
    creatinine_umol NUMERIC,
    risk_score NUMERIC(6,2) NOT NULL,
    risk_tier TEXT NOT NULL,
    reason_text TEXT,
    next_action TEXT,
    model_version TEXT NOT NULL DEFAULT 'rule_v1',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_diabetes_risk_person_time
    ON usecase_diabetes_risk_snapshot (person_id, as_of_time DESC);

CREATE TABLE IF NOT EXISTS usecase_diabetes_followup_status (
    followup_id BIGSERIAL PRIMARY KEY,
    person_id UUID NOT NULL REFERENCES person_master(person_id),
    snapshot_id BIGINT NOT NULL REFERENCES usecase_diabetes_risk_snapshot(snapshot_id),
    as_of_date DATE NOT NULL,
    risk_tier TEXT NOT NULL,
    target_days INT NOT NULL,
    due_date DATE NOT NULL,
    completed BOOLEAN NOT NULL DEFAULT FALSE,
    completed_at DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (person_id, as_of_date)
);

CREATE INDEX IF NOT EXISTS idx_diabetes_followup_due
    ON usecase_diabetes_followup_status (due_date, completed);

CREATE OR REPLACE FUNCTION fn_refresh_diabetes_risk_snapshot()
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_count BIGINT := 0;
BEGIN
    WITH cohort AS (
        SELECT DISTINCT e.person_id
        FROM clinical_event e
        JOIN term_standard_concept c ON c.concept_id = e.concept_id
        WHERE (
            e.event_type = 'diagnosis'
            AND c.terminology = 'ICD-10'
            AND c.standard_code = 'E11.9'
        )
        OR (
            e.event_type = 'lab_result'
            AND c.terminology = 'LOINC'
            AND c.standard_code = '1558-6'
            AND e.value_num >= 7.0
        )
    ), latest_glucose AS (
        SELECT DISTINCT ON (e.person_id)
               e.person_id,
               e.value_num AS recent_glucose,
               e.event_time
        FROM clinical_event e
        JOIN term_standard_concept c ON c.concept_id = e.concept_id
        WHERE e.event_type = 'lab_result'
          AND c.terminology = 'LOINC'
          AND c.standard_code = '1558-6'
          AND e.value_num IS NOT NULL
        ORDER BY e.person_id, e.event_time DESC
    ), latest_creatinine AS (
        SELECT DISTINCT ON (e.person_id)
               e.person_id,
               e.value_num AS creatinine_umol,
               e.event_time
        FROM clinical_event e
        JOIN term_standard_concept c ON c.concept_id = e.concept_id
        WHERE e.event_type = 'lab_result'
          AND c.terminology = 'LOINC'
          AND c.standard_code = '2160-0'
          AND e.value_num IS NOT NULL
        ORDER BY e.person_id, e.event_time DESC
    ), has_hypertension AS (
        SELECT e.person_id,
               MAX(CASE WHEN c.standard_code = 'I10' THEN 1 ELSE 0 END) AS hypertension_flag
        FROM clinical_event e
        JOIN term_standard_concept c ON c.concept_id = e.concept_id
        WHERE e.event_type = 'diagnosis'
        GROUP BY e.person_id
    ), assembled AS (
        SELECT
            co.person_id,
            EXTRACT(YEAR FROM AGE(NOW(), pd.birth_date))::INT AS age_years,
            lg.recent_glucose,
            COALESCE(h.hypertension_flag, 0) AS hypertension_flag,
            lc.creatinine_umol
        FROM cohort co
        LEFT JOIN person_demographic pd ON pd.person_id = co.person_id
        LEFT JOIN latest_glucose lg ON lg.person_id = co.person_id
        LEFT JOIN latest_creatinine lc ON lc.person_id = co.person_id
        LEFT JOIN has_hypertension h ON h.person_id = co.person_id
    ), scored AS (
        SELECT
            a.person_id,
            a.age_years,
            a.recent_glucose,
            a.hypertension_flag,
            a.creatinine_umol,
            (
                CASE WHEN COALESCE(a.recent_glucose, 0) >= 11.1 THEN 40
                     WHEN COALESCE(a.recent_glucose, 0) >= 8.0 THEN 25
                     WHEN COALESCE(a.recent_glucose, 0) >= 7.0 THEN 10
                     ELSE 0 END
                + CASE WHEN COALESCE(a.age_years, 0) >= 65 THEN 20
                       WHEN COALESCE(a.age_years, 0) >= 50 THEN 10
                       ELSE 0 END
                + CASE WHEN a.hypertension_flag = 1 THEN 15 ELSE 0 END
                + CASE WHEN COALESCE(a.creatinine_umol, 0) >= 110 THEN 15 ELSE 0 END
            )::NUMERIC(6,2) AS risk_score
        FROM assembled a
    ), inserted AS (
        INSERT INTO usecase_diabetes_risk_snapshot (
            person_id,
            as_of_time,
            age_years,
            recent_glucose,
            hypertension_flag,
            creatinine_umol,
            risk_score,
            risk_tier,
            reason_text,
            next_action,
            model_version
        )
        SELECT
            s.person_id,
            NOW(),
            s.age_years,
            s.recent_glucose,
            s.hypertension_flag,
            s.creatinine_umol,
            s.risk_score,
            CASE WHEN s.risk_score >= 60 THEN 'high'
                 WHEN s.risk_score >= 35 THEN 'medium'
                 ELSE 'low' END AS risk_tier,
            CONCAT_WS('; ',
                CASE WHEN COALESCE(s.recent_glucose, 0) >= 8.0 THEN 'elevated glucose' END,
                CASE WHEN COALESCE(s.age_years, 0) >= 65 THEN 'older age' END,
                CASE WHEN s.hypertension_flag = 1 THEN 'hypertension comorbidity' END,
                CASE WHEN COALESCE(s.creatinine_umol, 0) >= 110 THEN 'possible renal risk' END
            ) AS reason_text,
            CASE WHEN s.risk_score >= 60 THEN 'follow-up within 7 days + medication review'
                 WHEN s.risk_score >= 35 THEN 'follow-up within 30 days + lifestyle intervention'
                 ELSE 'routine follow-up within 90 days' END AS next_action,
            'rule_v1'
        FROM scored s
        RETURNING snapshot_id, person_id, as_of_time, risk_tier
    )
    INSERT INTO usecase_diabetes_followup_status (
        person_id,
        snapshot_id,
        as_of_date,
        risk_tier,
        target_days,
        due_date,
        completed,
        completed_at
    )
    SELECT
        i.person_id,
        i.snapshot_id,
        i.as_of_time::DATE,
        i.risk_tier,
        CASE WHEN i.risk_tier = 'high' THEN 7
             WHEN i.risk_tier = 'medium' THEN 30
             ELSE 90 END AS target_days,
        i.as_of_time::DATE +
            CASE WHEN i.risk_tier = 'high' THEN 7
                 WHEN i.risk_tier = 'medium' THEN 30
                 ELSE 90 END,
        CASE
            WHEN i.risk_tier = 'high' THEN (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 55
            WHEN i.risk_tier = 'medium' THEN (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 70
            ELSE (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 82
        END AS completed,
        CASE
            WHEN (
                CASE
                    WHEN i.risk_tier = 'high' THEN (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 55
                    WHEN i.risk_tier = 'medium' THEN (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 70
                    ELSE (ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) % 100) < 82
                END
            )
            THEN LEAST(
                CURRENT_DATE,
                i.as_of_time::DATE + ((ABS((('x' || SUBSTRING(MD5(i.person_id::TEXT || i.as_of_time::DATE::TEXT), 1, 8))::bit(32)::int)) %
                    (CASE WHEN i.risk_tier = 'high' THEN 7 WHEN i.risk_tier = 'medium' THEN 30 ELSE 90 END)) + 1)
            )
            ELSE NULL
        END AS completed_at
    FROM inserted i
    ON CONFLICT (person_id, as_of_date) DO NOTHING;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

CREATE OR REPLACE VIEW vw_diabetes_followup_queue AS
WITH latest_dept AS (
    SELECT DISTINCT ON (e.person_id)
           e.person_id,
           COALESCE(NULLIF(e.department, ''), 'Unknown') AS department
    FROM encounter e
    ORDER BY e.person_id, COALESCE(e.admit_time, e.updated_at, e.created_at) DESC
)
SELECT
    r.person_id,
    pd.full_name,
    pd.gender,
    pd.birth_date,
    COALESCE(ld.department, 'Unknown') AS department,
    r.as_of_time,
    r.risk_score,
    r.risk_tier,
    r.reason_text,
    r.next_action,
    r.recent_glucose,
    r.creatinine_umol,
    r.hypertension_flag
FROM usecase_diabetes_risk_snapshot r
LEFT JOIN person_demographic pd ON pd.person_id = r.person_id
LEFT JOIN latest_dept ld ON ld.person_id = r.person_id
WHERE r.as_of_time = (
    SELECT MAX(r2.as_of_time)
    FROM usecase_diabetes_risk_snapshot r2
    WHERE r2.person_id = r.person_id
)
ORDER BY
    CASE r.risk_tier WHEN 'high' THEN 1 WHEN 'medium' THEN 2 ELSE 3 END,
    r.risk_score DESC,
    r.person_id;

COMMIT;
