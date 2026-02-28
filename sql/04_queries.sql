-- 1) terminology mapping coverage
SELECT
    status,
    COUNT(*) AS cnt
FROM term_map
GROUP BY status
ORDER BY cnt DESC;

-- 2) unresolved mappings for manual workbench
SELECT
    sc.source_system,
    sc.domain,
    sc.local_code,
    sc.local_name,
    tm.status,
    tm.confidence
FROM term_map tm
JOIN term_source_code sc ON sc.source_code_id = tm.source_code_id
WHERE tm.status = 'unresolved'
ORDER BY sc.domain, sc.local_name;

-- 3) EMPI consolidated patients
SELECT
    p.person_id,
    pd.full_name,
    pd.birth_date,
    COUNT(pi.identity_id) AS identity_count
FROM person_master p
LEFT JOIN person_demographic pd ON pd.person_id = p.person_id
LEFT JOIN person_identity pi ON pi.person_id = p.person_id
GROUP BY p.person_id, pd.full_name, pd.birth_date
ORDER BY identity_count DESC;

-- 4) canonical events by type
SELECT event_type, COUNT(*) AS cnt
FROM clinical_event
GROUP BY event_type
ORDER BY cnt DESC;

-- 5) graph edges
SELECT relation_type, COUNT(*) AS cnt
FROM kg_edge
GROUP BY relation_type
ORDER BY cnt DESC;

-- 6) online feature values
SELECT
    f.feature_name,
    f.entity_id,
    f.feature_value_num,
    f.as_of_time
FROM feature_online_current f
ORDER BY f.feature_name, f.entity_id;

-- 7) lineage sample
SELECT *
FROM data_lineage
ORDER BY lineage_id DESC
LIMIT 20;
