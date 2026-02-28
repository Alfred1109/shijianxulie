# Semantic Layer Architecture

## 1. Terminology Mapping

### Core tables
- `term_source_code`: Local code dictionary from source systems.
- `term_standard_concept`: Standardized dictionary (ICD, SNOMED CT, LOINC, ATC).
- `term_map`: Mapping result with status, confidence, and strategy.
- `term_map_audit`: Full audit trail for mapping changes.
- `term_review_task`: Queue for unresolved terms.
- `term_review_action_audit`: Reviewer action log.

### Mapping workflow
1. Ingest source terms from staging tables.
2. Apply deterministic local-code mapping rules.
3. Mark unmapped terms as `unresolved`.
4. Create `term_review_task` for manual adjudication.
5. Write reviewer actions to audit trail.
6. Keep concept versioning via `version_tag`, `valid_from`, `valid_to`.

## 2. EMPI (Enterprise Master Patient Index)

### Core tables
- `person_master`: Global patient key (`person_id`).
- `person_identity`: Multi-source identity linkage.
- `person_demographic`: Consolidated demographic profile.
- `empi_link_candidate`: Candidate matching and decisions.
- `empi_match_score`: Rule-based probabilistic score breakdown.
- `empi_review_task`: Human-in-the-loop review queue.
- `empi_review_action_audit`: Review action trace.
- `empi_merge_audit`: Record of person merge operations.

### Matching strategy
- Tier 1 deterministic: strong ID exact match.
- Tier 2 weighted score: name/birth/phone/address/pinyin.
- Decision thresholds:
  - `>= 0.90` auto-link
  - `0.70 - 0.89` manual review
  - `< 0.70` reject

## 3. Encounter/Event Canonical Model

### Core tables
- `encounter`: Visit-level container.
- `clinical_event`: Time-ordered facts in normalized structure.

### Event examples
- `diagnosis`
- `lab_result`
- `medication_order`

Each event links to `person_id`, `encounter_id`, `concept_id`, and source metadata.

## 4. Knowledge Graph

### Core tables
- `kg_node`
- `kg_edge`

### Graph strategy
- Patients and concepts are represented as nodes.
- Events produce typed relations:
  - `has_diagnosis`
  - `has_lab_result`
  - `received_drug`

Each edge stores evidence (`evidence_event_id`) for explainability.

## 5. Feature Store

### Core tables
- `feature_registry`: canonical feature definition and version.
- `feature_snapshot_offline`: time-stamped training features.
- `feature_online_current`: latest serving features.
- `feature_job_run`: job audit and operational status.

### Demo features
- `recent_48h_max_glucose`
- `diabetes_diagnosis_flag`

## 6. Governance and Data Quality

### Core tables
- `data_lineage`: source-to-target trace by transform step.
- `access_audit_log`: actor/action/object-level access logs.
- `dq_rule`: declarative quality rule registry.
- `dq_result`: quality execution history.

## 7. API Layer

FastAPI service in `api/` exposes:
- terminology mapping query
- patient summary + timeline
- online feature query

This separates semantic persistence from consumption interfaces.

## 8. Production Hardening Checklist

- Add CDC and orchestration (Airflow/Prefect/Dagster).
- Add role-based authorization and column masking.
- Add term/EMPI reviewer UI and SLA tracking.
- Add feature freshness monitoring and backfill strategy.
- Add observability (query latency, queue depth, pipeline lag).
