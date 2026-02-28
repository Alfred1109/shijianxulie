-- Use-case KPI query templates

-- 1) Terminology unresolved ratio
SELECT
    COUNT(*) FILTER (WHERE status = 'unresolved')::numeric / NULLIF(COUNT(*), 0) AS unresolved_ratio
FROM term_map;

-- 2) EMPI potential duplicate ratio (patients with >1 strong national_id identity across systems should be monitored)
SELECT
    COUNT(*) FILTER (WHERE id_count > 3)::numeric / NULLIF(COUNT(*), 0) AS potential_duplicate_ratio
FROM (
    SELECT person_id, COUNT(*) AS id_count
    FROM person_identity
    GROUP BY person_id
) t;

-- 3) Event latency (source result_time/order_time to event_time proxy by created_at)
SELECT
    event_type,
    AVG(EXTRACT(EPOCH FROM (created_at - event_time)) / 60.0) AS avg_latency_min,
    PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (created_at - event_time)) / 60.0) AS p95_latency_min
FROM clinical_event
GROUP BY event_type
ORDER BY event_type;

-- 4) Feature freshness (minutes since last online update)
SELECT
    feature_name,
    AVG(EXTRACT(EPOCH FROM (NOW() - updated_at)) / 60.0) AS avg_staleness_min,
    MAX(EXTRACT(EPOCH FROM (NOW() - updated_at)) / 60.0) AS max_staleness_min
FROM feature_online_current
GROUP BY feature_name
ORDER BY feature_name;

-- 5) Review backlog
SELECT
    'term_review_open' AS metric,
    COUNT(*) AS value
FROM term_review_task
WHERE status = 'open'
UNION ALL
SELECT
    'empi_review_open' AS metric,
    COUNT(*) AS value
FROM empi_review_task
WHERE task_status = 'open';

-- 6) Graph relation density
SELECT
    relation_type,
    COUNT(*) AS edge_count
FROM kg_edge
GROUP BY relation_type
ORDER BY edge_count DESC;
