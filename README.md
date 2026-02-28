# Medical Holographic Semantic Layer (Complete Starter)

This project provides a full, runnable starter implementation for a medical semantic layer, including:

- Terminology mapping: ICD, SNOMED CT, LOINC, ATC
- EMPI (Enterprise Master Patient Index)
- Encounter/Event canonical model
- Clinical knowledge graph extraction
- Feature Store (offline + online)
- Data governance/audit scaffolding
- Production extension: probabilistic EMPI + review workflow + API service

## Folder Structure

- `sql/01_schema.sql`: full schema DDL
- `sql/02_seed_reference.sql`: standard concept seed + baseline dictionaries
- `data/demo_input.sql`: sample source/staging data
- `sql/03_demo_pipeline.sql`: end-to-end demo pipeline (mapping, EMPI, events, graph, features)
- `sql/04_queries.sql`: validation and usage queries
- `sql/05_production_enhancements.sql`: probabilistic EMPI, review tasks, DQ rules
- `api/`: FastAPI service skeleton
- `docs/architecture.md`: architecture and implementation notes
- `sql/08_usecase_kpis.sql`: practical KPI templates for clinical/ops governance
- `sql/09_usecase_diabetes.sql`: diabetes follow-up risk stratification use case objects
- `docs/blueprints.md`: single-hospital / group / regional deployment blueprints

## Runtime

Recommended: PostgreSQL 15+

## Quick Start (SQL)

1. Create database and connect.
2. Run SQL files in order:

```sql
\i sql/01_schema.sql
\i sql/02_seed_reference.sql
\i data/demo_input.sql
\i sql/03_demo_pipeline.sql
\i sql/04_queries.sql
\i sql/05_production_enhancements.sql
```

## API Quick Start

```bash
cd api
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env
uvicorn app.main:app --reload --port 8080
```

Example endpoints:

- `GET /healthz`
- `GET /terminology/mappings?status=unresolved`
- `GET /patients/{person_id}`
- `GET /patients/{person_id}/timeline?limit=200`
- `GET /features/online/{person_id}`

## Design Principles

- Keep source data immutable in staging.
- Perform terminology normalization before feature generation.
- Use EMPI confidence and audit records for merge/split safety.
- Ensure training/serving consistency via shared feature definitions.
- Keep graph edges traceable with evidence_id and source provenance.

## Next Step for Production

- Add CDC ingestion and job orchestration.
- Add terminology reviewer UI and API auth.
- Add privacy controls (de-identification/tokenization).
- Add feature freshness SLA and monitoring.

## Unified Command Runner (Recommended)

To reduce approval prompts, use a single prefix:

```bash
python tools/dev_runner.py <subcommand>
```

Subcommands:

- `init-db --db-url <dsn>`: run bootstrap SQL (`01,02,demo,03,05,06`)
- `bootstrap-all --db-url <dsn>`: run `init-db + api-install + run-dq` in sequence
- `status --db-url <dsn> --api-base <url>`: one-screen status summary (DB + API + queues + DQ)
- `usecase-diabetes-init --db-url <dsn>`: create diabetes use case objects
- `usecase-diabetes-refresh --db-url <dsn>`: refresh diabetes risk queue and print top rows
- `run-queries --db-url <dsn>`: run `04_queries.sql` and `07_operational_examples.sql`
- `run-dq --db-url <dsn>`: execute `fn_run_dq_rules()` and print latest results
- `dq-latest --db-url <dsn>`: print recent data quality execution results
- `term-review-open --db-url <dsn>`: list open terminology review tasks
- `empi-review-open --db-url <dsn>`: list open EMPI review tasks
- `term-approve --task-id ... --reviewer ... --concept-id ... --mapping-type ... --confidence ...`: approve terminology task via API
- `term-reject --task-id ... --reviewer ... --note ...`: reject terminology task via API
- `empi-link --task-id ... --reviewer ...`: approve EMPI task by linking to existing person via API
- `empi-create-person --task-id ... --reviewer ...`: approve EMPI task by creating new person via API
- `review-auto --reviewer-term ... --reviewer-empi ... [--dry-run]`: auto process low-risk review tasks using thresholds
- `api-install`: create `api/.venv` and install dependencies
- `api-run --host 127.0.0.1 --port 8080 --reload`: start API service
- `api-health --url http://127.0.0.1:8080/healthz`: health check

Typical flow:

```bash
python tools/dev_runner.py bootstrap-all
python tools/dev_runner.py usecase-diabetes-refresh
python tools/dev_runner.py api-run --reload
python tools/dev_runner.py api-health
python tools/dev_runner.py status
python tools/dev_runner.py review-auto --reviewer-term terminology_bot --reviewer-empi empi_bot --dry-run
```

Auto-review notes:

- Default behavior:
  - EMPI open tasks with `suggested_score >= 0.85` and existing candidate are auto-linked.
  - Term tasks are auto-approved only when `proposed_concept_id + proposed_mapping_type` exist and `proposed_confidence >= 0.98`.
- `--dry-run` is strongly recommended first.
- Use `--auto-create-no-candidate` only if your governance allows automatic person creation.

Tip: in approval dialog, persist approval for the prefix `python tools/dev_runner.py`.
This usually covers 90%+ of day-to-day operations.

Diabetes use case API:

- `POST /usecases/diabetes/refresh`
- `GET /usecases/diabetes/queue?risk_tier=high&limit=200`



Dashboard page:

- GET /dashboard/diabetes (UI)



## SQLite Quick Start

`ash
python tools/dev_runner.py usecase-diabetes-init --db-url sqlite:///../data/medical_semantic.sqlite
python tools/dev_runner.py api-install
python tools/dev_runner.py api-run --reload
` 

Open:
- http://127.0.0.1:8080/dashboard/diabetes

