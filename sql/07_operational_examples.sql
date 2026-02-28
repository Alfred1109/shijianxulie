-- 1) Run DQ checks
SELECT fn_run_dq_rules();

SELECT r.result_id, q.rule_name, r.failed_count, r.status, r.run_time
FROM dq_result r
JOIN dq_rule q ON q.rule_id = r.rule_id
ORDER BY r.result_id DESC
LIMIT 20;

-- 2) Approve first open term review task (replace values in real run)
-- SELECT fn_term_review_approve(
--     p_task_id := 1,
--     p_reviewer := 'terminology_admin',
--     p_concept_id := '00000000-0000-0000-0000-000000000000',
--     p_mapping_type := 'exact',
--     p_confidence := 0.98
-- );

-- 3) Reject term review task
-- SELECT fn_term_review_reject(
--     p_task_id := 2,
--     p_reviewer := 'terminology_admin',
--     p_note := 'insufficient evidence'
-- );

-- 4) EMPI review: link to existing
-- SELECT fn_empi_review_link(
--     p_task_id := 10,
--     p_reviewer := 'empi_reviewer'
-- );

-- 5) EMPI review: create new person
-- SELECT fn_empi_review_create_person(
--     p_task_id := 11,
--     p_reviewer := 'empi_reviewer'
-- );

-- 6) Inspect queues
SELECT * FROM term_review_task WHERE status = 'open' ORDER BY opened_at;
SELECT * FROM empi_review_task WHERE task_status = 'open' ORDER BY opened_at;
