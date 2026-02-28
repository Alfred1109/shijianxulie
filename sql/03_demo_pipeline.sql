BEGIN;

-- ============================================
-- A) Terminology mapping (auto + unresolved queue)
-- ============================================

INSERT INTO term_source_code (source_system, domain, local_code, local_name)
SELECT DISTINCT source_system, 'diagnosis', diag_local_code, diag_local_name FROM stg_diagnosis
ON CONFLICT DO NOTHING;

INSERT INTO term_source_code (source_system, domain, local_code, local_name)
SELECT DISTINCT source_system, 'lab', lab_local_code, lab_local_name FROM stg_lab_result
ON CONFLICT DO NOTHING;

INSERT INTO term_source_code (source_system, domain, local_code, local_name)
SELECT DISTINCT source_system, 'medication', med_local_code, med_local_name FROM stg_medication_order
ON CONFLICT DO NOTHING;

WITH rules AS (
    SELECT * FROM (VALUES
        ('diagnosis', 'DIA1001', 'ICD-10', 'E11.9', 'exact', 0.9900, 'local_code_rule_v1'),
        ('diagnosis', 'DIA2001', 'ICD-10', 'I10',   'exact', 0.9900, 'local_code_rule_v1'),
        ('lab',       'LAB1001', 'LOINC',  '2160-0','exact', 0.9950, 'local_code_rule_v1'),
        ('lab',       'LAB1002', 'LOINC',  '1558-6','exact', 0.9950, 'local_code_rule_v1'),
        ('medication','MED1001', 'ATC',    'A10BA02','related',0.9700,'local_code_rule_v1'),
        ('medication','MED1002', 'ATC',    'C09AA05','related',0.9700,'local_code_rule_v1')
    ) AS t(domain, local_code, terminology, standard_code, mapping_type, confidence, map_rule)
), matches AS (
    SELECT sc.source_code_id, c.concept_id, r.mapping_type::mapping_type AS mtype, r.confidence, r.map_rule
    FROM term_source_code sc
    JOIN rules r
      ON r.domain = sc.domain
     AND r.local_code = sc.local_code
    JOIN term_standard_concept c
      ON c.terminology = r.terminology
     AND c.standard_code = r.standard_code
     AND c.is_active = TRUE
)
INSERT INTO term_map (source_code_id, concept_id, mapping_type, confidence, status, map_rule)
SELECT source_code_id, concept_id, mtype, confidence, 'auto_mapped', map_rule
FROM matches
ON CONFLICT (source_code_id)
DO UPDATE SET
    concept_id = EXCLUDED.concept_id,
    mapping_type = EXCLUDED.mapping_type,
    confidence = EXCLUDED.confidence,
    status = 'auto_mapped',
    map_rule = EXCLUDED.map_rule,
    updated_at = NOW();

INSERT INTO term_map (source_code_id, status, confidence, map_rule)
SELECT sc.source_code_id, 'unresolved', 0, 'unmapped_queue'
FROM term_source_code sc
LEFT JOIN term_map tm ON tm.source_code_id = sc.source_code_id
WHERE tm.source_code_id IS NULL
ON CONFLICT (source_code_id) DO NOTHING;

-- ============================================
-- B) EMPI matching and person resolution
-- ============================================

WITH det AS (
    SELECT spi.stg_id, pm.person_id
    FROM stg_patient_identity spi
    JOIN person_identity pi
      ON pi.id_type = spi.id_type
     AND pi.id_value = spi.id_value
    JOIN person_master pm ON pm.person_id = pi.person_id
    WHERE spi.id_type = 'national_id'
)
INSERT INTO empi_link_candidate (stg_id, candidate_person_id, score, decision, reason)
SELECT stg_id, person_id, 1.0000, 'auto_link', 'exact national_id'
FROM det
ON CONFLICT DO NOTHING;

CREATE TEMP TABLE tmp_unmatched AS
SELECT spi.*
FROM stg_patient_identity spi
LEFT JOIN empi_link_candidate c ON c.stg_id = spi.stg_id
WHERE c.stg_id IS NULL;

CREATE TEMP TABLE tmp_group_id AS
SELECT id_value, gen_random_uuid() AS person_id
FROM tmp_unmatched
WHERE id_type = 'national_id'
GROUP BY id_value;

CREATE TEMP TABLE tmp_new_person_map AS
SELECT u.stg_id,
       CASE
           WHEN u.id_type = 'national_id' THEN g.person_id
           ELSE gen_random_uuid()
       END AS person_id
FROM tmp_unmatched u
LEFT JOIN tmp_group_id g
  ON u.id_type = 'national_id'
 AND u.id_value = g.id_value;

INSERT INTO person_master (person_id)
SELECT DISTINCT person_id FROM tmp_new_person_map
ON CONFLICT DO NOTHING;

INSERT INTO empi_link_candidate (stg_id, candidate_person_id, score, decision, reason)
SELECT stg_id, person_id,
       CASE WHEN EXISTS (SELECT 1 FROM tmp_unmatched u WHERE u.stg_id = m.stg_id AND u.id_type = 'national_id') THEN 0.9700 ELSE 0.9100 END,
       'auto_create',
       'new person from unmatched source'
FROM tmp_new_person_map m
ON CONFLICT DO NOTHING;

WITH final_link AS (
    SELECT DISTINCT ON (stg_id)
           stg_id,
           candidate_person_id AS person_id
    FROM empi_link_candidate
    WHERE decision IN ('auto_link', 'auto_create', 'approved')
    ORDER BY stg_id, score DESC, candidate_id DESC
)
INSERT INTO person_identity (person_id, source_system, source_patient_id, id_type, id_value, confidence, is_primary)
SELECT fl.person_id,
       spi.source_system,
       spi.source_patient_id,
       spi.id_type,
       spi.id_value,
       CASE WHEN spi.id_type = 'national_id' THEN 1.0 ELSE 0.91 END,
       (spi.id_type = 'national_id')
FROM final_link fl
JOIN stg_patient_identity spi ON spi.stg_id = fl.stg_id
ON CONFLICT (source_system, source_patient_id, id_type, id_value) DO NOTHING;

WITH final_link AS (
    SELECT DISTINCT ON (stg_id)
           stg_id,
           candidate_person_id AS person_id
    FROM empi_link_candidate
    WHERE decision IN ('auto_link', 'auto_create', 'approved')
    ORDER BY stg_id, score DESC, candidate_id DESC
)
INSERT INTO person_demographic (person_id, full_name, full_name_pinyin, gender, birth_date, phone, address, source_of_truth)
SELECT DISTINCT ON (fl.person_id)
       fl.person_id,
       spi.patient_name,
       spi.patient_name_pinyin,
       spi.gender,
       spi.birth_date,
       spi.phone,
       spi.address,
       spi.source_system
FROM final_link fl
JOIN stg_patient_identity spi ON spi.stg_id = fl.stg_id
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

DROP TABLE IF EXISTS tmp_unmatched;
DROP TABLE IF EXISTS tmp_group_id;
DROP TABLE IF EXISTS tmp_new_person_map;

-- ============================================
-- C) Encounter/Event canonicalization
-- ============================================

INSERT INTO encounter (person_id, source_system, source_encounter_id, encounter_class, admit_time, discharge_time, department, attending_physician)
SELECT pi.person_id,
       se.source_system,
       se.source_encounter_id,
       se.encounter_class,
       se.admit_time,
       se.discharge_time,
       se.department,
       se.attending_physician
FROM stg_encounter se
JOIN person_identity pi
  ON pi.source_system = se.source_system
 AND pi.source_patient_id = se.source_patient_id
ON CONFLICT (source_system, source_encounter_id)
DO UPDATE SET
    person_id = EXCLUDED.person_id,
    encounter_class = EXCLUDED.encounter_class,
    admit_time = EXCLUDED.admit_time,
    discharge_time = EXCLUDED.discharge_time,
    department = EXCLUDED.department,
    attending_physician = EXCLUDED.attending_physician,
    updated_at = NOW();

INSERT INTO clinical_event (
    encounter_id, person_id, event_type, event_time, source_system, source_record_key,
    performer, concept_id, value_text, payload
)
SELECT e.encounter_id,
       e.person_id,
       'diagnosis',
       d.diag_time,
       d.source_system,
       CONCAT('diag:', d.stg_id),
       d.clinician,
       tm.concept_id,
       d.diag_local_name,
       d.payload
FROM stg_diagnosis d
JOIN encounter e
  ON e.source_system = d.source_system
 AND e.source_encounter_id = d.source_encounter_id
LEFT JOIN term_source_code sc
  ON sc.source_system = d.source_system
 AND sc.domain = 'diagnosis'
 AND COALESCE(sc.local_code, '') = COALESCE(d.diag_local_code, '')
 AND sc.local_name = d.diag_local_name
LEFT JOIN term_map tm ON tm.source_code_id = sc.source_code_id
ON CONFLICT (source_system, source_record_key, event_type) DO NOTHING;

INSERT INTO clinical_event (
    encounter_id, person_id, event_type, event_time, source_system, source_record_key,
    concept_id, value_num, value_text, unit, payload
)
SELECT e.encounter_id,
       e.person_id,
       'lab_result',
       COALESCE(l.result_time, l.specimen_time),
       l.source_system,
       CONCAT('lab:', l.stg_id),
       tm.concept_id,
       l.result_value,
       l.result_text,
       l.unit,
       l.payload
FROM stg_lab_result l
JOIN encounter e
  ON e.source_system = l.source_system
 AND e.source_encounter_id = l.source_encounter_id
LEFT JOIN term_source_code sc
  ON sc.source_system = l.source_system
 AND sc.domain = 'lab'
 AND COALESCE(sc.local_code, '') = COALESCE(l.lab_local_code, '')
 AND sc.local_name = l.lab_local_name
LEFT JOIN term_map tm ON tm.source_code_id = sc.source_code_id
ON CONFLICT (source_system, source_record_key, event_type) DO NOTHING;

INSERT INTO clinical_event (
    encounter_id, person_id, event_type, event_time, source_system, source_record_key,
    concept_id, value_text, payload
)
SELECT e.encounter_id,
       e.person_id,
       'medication_order',
       m.order_time,
       m.source_system,
       CONCAT('med:', m.stg_id),
       tm.concept_id,
       CONCAT_WS(' | ', m.med_local_name, m.dose, m.route, m.frequency),
       m.payload
FROM stg_medication_order m
JOIN encounter e
  ON e.source_system = m.source_system
 AND e.source_encounter_id = m.source_encounter_id
LEFT JOIN term_source_code sc
  ON sc.source_system = m.source_system
 AND sc.domain = 'medication'
 AND COALESCE(sc.local_code, '') = COALESCE(m.med_local_code, '')
 AND sc.local_name = m.med_local_name
LEFT JOIN term_map tm ON tm.source_code_id = sc.source_code_id
ON CONFLICT (source_system, source_record_key, event_type) DO NOTHING;

-- ============================================
-- D) Knowledge graph extraction
-- ============================================

INSERT INTO kg_node (node_type, node_key, node_label, attrs)
SELECT 'patient', p.person_id::TEXT, COALESCE(pd.full_name, p.person_id::TEXT),
       jsonb_build_object('gender', pd.gender, 'birth_date', pd.birth_date)
FROM person_master p
LEFT JOIN person_demographic pd ON pd.person_id = p.person_id
ON CONFLICT (node_type, node_key) DO NOTHING;

INSERT INTO kg_node (node_type, node_key, node_label, concept_id, attrs)
SELECT DISTINCT
       'concept',
       c.concept_id::TEXT,
       c.standard_name,
       c.concept_id,
       jsonb_build_object('terminology', c.terminology, 'code', c.standard_code, 'domain', c.domain)
FROM term_standard_concept c
JOIN clinical_event e ON e.concept_id = c.concept_id
ON CONFLICT (node_type, node_key) DO NOTHING;

WITH patient_nodes AS (
    SELECT node_id, node_key::uuid AS person_id
    FROM kg_node
    WHERE node_type = 'patient'
), concept_nodes AS (
    SELECT node_id, concept_id
    FROM kg_node
    WHERE node_type = 'concept'
)
INSERT INTO kg_edge (src_node_id, dst_node_id, relation_type, encounter_id, evidence_event_id, valid_time, confidence, source_system)
SELECT pn.node_id,
       cn.node_id,
       CASE e.event_type
           WHEN 'diagnosis' THEN 'has_diagnosis'
           WHEN 'lab_result' THEN 'has_lab_result'
           WHEN 'medication_order' THEN 'received_drug'
           ELSE 'related_to'
       END,
       e.encounter_id,
       e.event_id,
       e.event_time,
       0.95,
       e.source_system
FROM clinical_event e
JOIN patient_nodes pn ON pn.person_id = e.person_id
JOIN concept_nodes cn ON cn.concept_id = e.concept_id;

-- ============================================
-- E) Feature store materialization
-- ============================================

INSERT INTO feature_registry
(feature_name, entity_type, data_type, description, transform_sql, owner_team, version_tag)
VALUES
(
'recent_48h_max_glucose',
'person',
'numeric',
'Max glucose value in last 48 hours',
$$
SELECT person_id AS entity_id,
       MAX(value_num) AS feature_value_num,
       NOW() AS as_of_time
FROM clinical_event e
JOIN term_standard_concept c ON c.concept_id = e.concept_id
WHERE e.event_type = 'lab_result'
  AND c.terminology = 'LOINC'
  AND c.standard_code = '1558-6'
  AND e.event_time >= NOW() - INTERVAL '48 hour'
GROUP BY person_id
$$,
'DataScience',
'v1'
),
(
'diabetes_diagnosis_flag',
'person',
'numeric',
'1 if patient has ICD-10 E11.9 diagnosis ever',
$$
SELECT person_id AS entity_id,
       MAX(CASE WHEN c.standard_code = 'E11.9' THEN 1 ELSE 0 END)::numeric AS feature_value_num,
       NOW() AS as_of_time
FROM clinical_event e
JOIN term_standard_concept c ON c.concept_id = e.concept_id
WHERE e.event_type = 'diagnosis'
GROUP BY person_id
$$,
'DataScience',
'v1'
)
ON CONFLICT (feature_name) DO NOTHING;

INSERT INTO feature_snapshot_offline (feature_name, entity_id, event_time, feature_value_num)
SELECT 'recent_48h_max_glucose', e.person_id, NOW(), MAX(e.value_num)
FROM clinical_event e
JOIN term_standard_concept c ON c.concept_id = e.concept_id
WHERE e.event_type = 'lab_result'
  AND c.standard_code = '1558-6'
  AND e.event_time >= NOW() - INTERVAL '48 hour'
GROUP BY e.person_id;

INSERT INTO feature_snapshot_offline (feature_name, entity_id, event_time, feature_value_num)
SELECT 'diabetes_diagnosis_flag', e.person_id, NOW(),
       MAX(CASE WHEN c.standard_code = 'E11.9' THEN 1 ELSE 0 END)::numeric
FROM clinical_event e
JOIN term_standard_concept c ON c.concept_id = e.concept_id
WHERE e.event_type = 'diagnosis'
GROUP BY e.person_id;

INSERT INTO feature_online_current (feature_name, entity_id, as_of_time, feature_value_num)
SELECT DISTINCT ON (feature_name, entity_id)
       feature_name,
       entity_id,
       event_time,
       feature_value_num
FROM feature_snapshot_offline
ORDER BY feature_name, entity_id, event_time DESC
ON CONFLICT (feature_name, entity_id)
DO UPDATE SET
    as_of_time = EXCLUDED.as_of_time,
    feature_value_num = EXCLUDED.feature_value_num,
    updated_at = NOW();

-- ============================================
-- F) lineage examples
-- ============================================

INSERT INTO data_lineage (target_table, target_record_key, source_table, source_record_key, transform_step)
SELECT 'clinical_event', e.event_id::TEXT, 'stg_diagnosis', d.stg_id::TEXT, 'diagnosis_to_event'
FROM clinical_event e
JOIN stg_diagnosis d ON e.source_record_key = CONCAT('diag:', d.stg_id);

COMMIT;
