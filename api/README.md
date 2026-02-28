# API Service (FastAPI)

## Setup

```bash
cd api
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env
```

## Run

```bash
uvicorn app.main:app --reload --port 8080
```

## Endpoints

- `GET /healthz`
- `GET /terminology/mappings?status=unresolved&domain=lab`
- `GET /patients/{person_id}`
- `GET /patients/{person_id}/timeline?limit=200`
- `GET /features/online/{person_id}`
- `GET /ops/review/terms/open`
- `POST /ops/review/terms/{task_id}/approve`
- `POST /ops/review/terms/{task_id}/reject`
- `GET /ops/review/empi/open`
- `POST /ops/review/empi/{task_id}/link`
- `POST /ops/review/empi/{task_id}/create-person`
- `POST /ops/dq/run`

## Notes

- API uses PostgreSQL connection pool (`psycopg_pool`).
- API assumes SQL schema and pipeline have already been executed.

- POST /usecases/diabetes/refresh
- GET /usecases/diabetes/queue?risk_tier=high&limit=200

- GET /dashboard/diabetes (UI page)


- GET /usecases/diabetes/department-summary?limit=12 
- GET /usecases/diabetes/followup-trend?days=30 

