#!/usr/bin/env python3
"""
Unified local runner for common project operations.

Usage examples:
  python tools/dev_runner.py init-db --db-url postgresql://postgres:postgres@localhost:5432/medical_semantic
  python tools/dev_runner.py bootstrap-all
  python tools/dev_runner.py usecase-diabetes-init
  python tools/dev_runner.py usecase-diabetes-refresh
  python tools/dev_runner.py status
  python tools/dev_runner.py review-auto --reviewer-term terminology_bot --reviewer-empi empi_bot --dry-run
  python tools/dev_runner.py term-review-open
  python tools/dev_runner.py empi-review-open
  python tools/dev_runner.py term-approve --task-id 1 --reviewer terminology_admin --concept-id 00000000-0000-0000-0000-000000000000 --mapping-type exact --confidence 0.98
  python tools/dev_runner.py run-queries
  python tools/dev_runner.py run-dq
  python tools/dev_runner.py dq-latest
  python tools/dev_runner.py api-install
  python tools/dev_runner.py api-run --port 8080
  python tools/dev_runner.py api-health --url http://127.0.0.1:8080/healthz
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import time
import json
import urllib.error
import urllib.request
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SQL_DIR = ROOT / "sql"
DATA_DIR = ROOT / "data"
API_DIR = ROOT / "api"
VENV_PYTHON = API_DIR / ".venv" / "Scripts" / "python.exe"
VENV_UVICORN = API_DIR / ".venv" / "Scripts" / "uvicorn.exe"

DEFAULT_DB_URL = os.getenv(
    "DB_DSN",
    "sqlite:///../data/medical_semantic.sqlite",
)

BOOTSTRAP_SQL = [
    SQL_DIR / "01_schema.sql",
    SQL_DIR / "02_seed_reference.sql",
    DATA_DIR / "demo_input.sql",
    SQL_DIR / "03_demo_pipeline.sql",
    SQL_DIR / "05_production_enhancements.sql",
    SQL_DIR / "06_operational_functions.sql",
]

QUERY_SQL = [
    SQL_DIR / "04_queries.sql",
    SQL_DIR / "07_operational_examples.sql",
]

USECASE_SQL = [
    SQL_DIR / "09_usecase_diabetes.sql",
]


def run_cmd(cmd: list[str], cwd: Path | None = None) -> None:
    print(f"[cmd] {' '.join(cmd)}")
    result = subprocess.run(cmd, cwd=str(cwd) if cwd else None)
    if result.returncode != 0:
        raise SystemExit(result.returncode)


def run_psql_file(db_url: str, sql_file: Path) -> None:
    if not sql_file.exists():
        raise SystemExit(f"SQL file not found: {sql_file}")
    run_cmd(["psql", db_url, "-v", "ON_ERROR_STOP=1", "-f", str(sql_file)])


def is_sqlite_dsn(db_url: str) -> bool:
    return db_url.startswith("sqlite:///")


def run_psql_query(db_url: str, sql: str) -> str:
    result = subprocess.run(
        ["psql", db_url, "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", sql],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise SystemExit(result.returncode)
    return result.stdout.strip()


def run_psql_rows(db_url: str, sql: str) -> list[list[str]]:
    result = subprocess.run(
        ["psql", db_url, "-t", "-A", "-F", "\t", "-v", "ON_ERROR_STOP=1", "-c", sql],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise SystemExit(result.returncode)
    lines = [line for line in result.stdout.splitlines() if line.strip()]
    return [line.split("\t") for line in lines]


def api_post_json(url: str, payload: dict[str, object], timeout: int = 20) -> dict[str, object]:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url=url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        body = resp.read().decode("utf-8", errors="replace")
        return json.loads(body)


def cmd_init_db(args: argparse.Namespace) -> None:
    db_url = args.db_url
    print(f"[info] initializing database: {db_url}")
    for sql_file in BOOTSTRAP_SQL:
        run_psql_file(db_url, sql_file)
    print("[ok] database bootstrap completed")


def cmd_run_queries(args: argparse.Namespace) -> None:
    db_url = args.db_url
    print(f"[info] running query scripts: {db_url}")
    for sql_file in QUERY_SQL:
        run_psql_file(db_url, sql_file)
    print("[ok] query scripts executed")


def cmd_run_dq(args: argparse.Namespace) -> None:
    db_url = args.db_url
    run_cmd(["psql", db_url, "-v", "ON_ERROR_STOP=1", "-c", "SELECT fn_run_dq_rules();"])
    cmd_dq_latest(args)
    print("[ok] dq run completed")


def cmd_dq_latest(args: argparse.Namespace) -> None:
    db_url = args.db_url
    run_cmd(
        [
            "psql",
            db_url,
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SELECT r.result_id, q.rule_name, r.failed_count, r.status, r.run_time "
            "FROM dq_result r JOIN dq_rule q ON q.rule_id = r.rule_id "
            "ORDER BY r.result_id DESC LIMIT 20;",
        ]
    )


def cmd_term_review_open(args: argparse.Namespace) -> None:
    db_url = args.db_url
    run_cmd(
        [
            "psql",
            db_url,
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SELECT trt.task_id, sc.source_system, sc.domain, sc.local_code, sc.local_name, trt.status, trt.opened_at "
            "FROM term_review_task trt JOIN term_source_code sc ON sc.source_code_id = trt.source_code_id "
            "WHERE trt.status = 'open' ORDER BY trt.opened_at ASC;",
        ]
    )


def cmd_empi_review_open(args: argparse.Namespace) -> None:
    db_url = args.db_url
    run_cmd(
        [
            "psql",
            db_url,
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SELECT task_id, stg_id, candidate_person_id, suggested_score, task_status, priority, opened_at "
            "FROM empi_review_task WHERE task_status = 'open' ORDER BY opened_at ASC;",
        ]
    )


def cmd_status(args: argparse.Namespace) -> None:
    db_url = args.db_url
    api_url = args.api_base.rstrip("/")

    print("[info] status summary")
    if is_sqlite_dsn(db_url):
        print("[status] db=sqlite (via API endpoints)")
        try:
            with urllib.request.urlopen(f"{api_url}/healthz", timeout=3) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                print(f"[status] api={resp.status} {body}")
        except urllib.error.URLError as exc:
            print(f"[status] api=down ({exc})")
            return
        try:
            with urllib.request.urlopen(f"{api_url}/usecases/diabetes/queue?limit=1", timeout=5) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                print(f"[status] queue_sample={body[:200]}")
        except urllib.error.URLError as exc:
            print(f"[status] queue=unavailable ({exc})")
        return

    db_ok = run_psql_query(db_url, "SELECT 'ok'")
    open_term = run_psql_query(db_url, "SELECT COUNT(*) FROM term_review_task WHERE status = 'open';")
    open_empi = run_psql_query(db_url, "SELECT COUNT(*) FROM empi_review_task WHERE task_status = 'open';")
    latest_dq = run_psql_query(
        db_url,
        "SELECT COALESCE(string_agg(rule_name || ':' || status || '(' || failed_count || ')', ', '), 'none') "
        "FROM ("
        "SELECT q.rule_name, r.status, r.failed_count "
        "FROM dq_result r JOIN dq_rule q ON q.rule_id = r.rule_id "
        "ORDER BY r.result_id DESC LIMIT 5"
        ") t;",
    )

    print(f"[status] db={db_ok or 'unknown'}")
    print(f"[status] term_review_open={open_term or '0'}")
    print(f"[status] empi_review_open={open_empi or '0'}")
    print(f"[status] dq_latest={latest_dq}")

    try:
        with urllib.request.urlopen(f"{api_url}/healthz", timeout=3) as resp:
            body = resp.read().decode("utf-8", errors="replace")
            print(f"[status] api={resp.status} {body}")
    except urllib.error.URLError as exc:
        print(f"[status] api=down ({exc})")


def cmd_term_approve(args: argparse.Namespace) -> None:
    url = f"{args.api_base.rstrip('/')}/ops/review/terms/{args.task_id}/approve"
    payload = {
        "reviewer": args.reviewer,
        "concept_id": args.concept_id,
        "mapping_type": args.mapping_type,
        "confidence": args.confidence,
    }
    result = api_post_json(url, payload)
    print(f"[ok] {result}")


def cmd_term_reject(args: argparse.Namespace) -> None:
    url = f"{args.api_base.rstrip('/')}/ops/review/terms/{args.task_id}/reject"
    payload = {
        "reviewer": args.reviewer,
        "note": args.note,
    }
    result = api_post_json(url, payload)
    print(f"[ok] {result}")


def cmd_empi_link(args: argparse.Namespace) -> None:
    url = f"{args.api_base.rstrip('/')}/ops/review/empi/{args.task_id}/link"
    payload = {"reviewer": args.reviewer}
    result = api_post_json(url, payload)
    print(f"[ok] {result}")


def cmd_empi_create_person(args: argparse.Namespace) -> None:
    url = f"{args.api_base.rstrip('/')}/ops/review/empi/{args.task_id}/create-person"
    payload = {"reviewer": args.reviewer}
    result = api_post_json(url, payload)
    print(f"[ok] {result}")


def cmd_review_auto(args: argparse.Namespace) -> None:
    db_url = args.db_url
    api_base = args.api_base.rstrip("/")
    dry_run = args.dry_run

    term_sql = (
        "SELECT task_id, proposed_concept_id::text, proposed_mapping_type::text, proposed_confidence::text "
        "FROM term_review_task "
        "WHERE status = 'open' "
        "AND proposed_concept_id IS NOT NULL "
        "AND proposed_mapping_type IS NOT NULL "
        f"AND proposed_confidence >= {args.term_min_confidence} "
        "ORDER BY opened_at ASC "
        f"LIMIT {args.limit};"
    )
    empi_sql = (
        "SELECT task_id, candidate_person_id::text, suggested_score::text "
        "FROM empi_review_task "
        "WHERE task_status = 'open' "
        "AND candidate_person_id IS NOT NULL "
        f"AND suggested_score >= {args.empi_min_score} "
        "ORDER BY opened_at ASC "
        f"LIMIT {args.limit};"
    )

    term_rows = run_psql_rows(db_url, term_sql)
    empi_rows = run_psql_rows(db_url, empi_sql)

    term_done = 0
    empi_done = 0
    empi_create_done = 0

    print(f"[info] auto-review candidates: term={len(term_rows)}, empi_link={len(empi_rows)}")

    for row in term_rows:
        task_id, concept_id, mapping_type, confidence = row[0], row[1], row[2], row[3]
        if dry_run:
            print(
                "[dry-run] term-approve "
                f"task_id={task_id} concept_id={concept_id} mapping_type={mapping_type} confidence={confidence}"
            )
            continue
        payload = {
            "reviewer": args.reviewer_term,
            "concept_id": concept_id,
            "mapping_type": mapping_type,
            "confidence": float(confidence),
        }
        api_post_json(f"{api_base}/ops/review/terms/{task_id}/approve", payload)
        term_done += 1

    for row in empi_rows:
        task_id = row[0]
        if dry_run:
            print(f"[dry-run] empi-link task_id={task_id}")
            continue
        payload = {"reviewer": args.reviewer_empi}
        api_post_json(f"{api_base}/ops/review/empi/{task_id}/link", payload)
        empi_done += 1

    if args.auto_create_no_candidate:
        empi_create_sql = (
            "SELECT task_id "
            "FROM empi_review_task "
            "WHERE task_status = 'open' "
            "AND candidate_person_id IS NULL "
            "ORDER BY opened_at ASC "
            f"LIMIT {args.limit};"
        )
        empi_create_rows = run_psql_rows(db_url, empi_create_sql)
        print(f"[info] auto-create candidates: empi_create={len(empi_create_rows)}")
        for row in empi_create_rows:
            task_id = row[0]
            if dry_run:
                print(f"[dry-run] empi-create-person task_id={task_id}")
                continue
            payload = {"reviewer": args.reviewer_empi}
            api_post_json(f"{api_base}/ops/review/empi/{task_id}/create-person", payload)
            empi_create_done += 1

    if dry_run:
        print("[ok] dry-run completed, no task was changed")
        return

    print(
        "[ok] auto-review completed: "
        f"term_approved={term_done}, empi_linked={empi_done}, empi_created={empi_create_done}"
    )


def cmd_bootstrap_all(args: argparse.Namespace) -> None:
    print("[info] running bootstrap-all")
    if is_sqlite_dsn(args.db_url):
        print("[info] sqlite backend detected, skipping postgres init-db/run-dq")
    else:
        cmd_init_db(args)
    cmd_usecase_diabetes_init(args)
    cmd_api_install(args)
    if not is_sqlite_dsn(args.db_url):
        cmd_run_dq(args)
    print("[ok] bootstrap-all completed")


def cmd_usecase_diabetes_init(args: argparse.Namespace) -> None:
    db_url = args.db_url
    print(f"[info] initializing diabetes usecase objects: {db_url}")
    if is_sqlite_dsn(db_url):
        run_cmd([sys.executable, str(ROOT / "tools" / "init_sqlite_demo.py"), "--db-url", db_url], cwd=ROOT)
    else:
        for sql_file in USECASE_SQL:
            run_psql_file(db_url, sql_file)
    print("[ok] diabetes usecase SQL initialized")


def cmd_usecase_diabetes_refresh(args: argparse.Namespace) -> None:
    db_url = args.db_url
    if is_sqlite_dsn(db_url):
        try:
            with urllib.request.urlopen("http://127.0.0.1:8080/usecases/diabetes/refresh", timeout=10) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                print(f"[ok] refresh via API: {body}")
            with urllib.request.urlopen("http://127.0.0.1:8080/usecases/diabetes/queue?limit=20", timeout=10) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                print(f"[ok] queue sample: {body[:500]}")
            return
        except urllib.error.URLError as exc:
            raise SystemExit(
                "sqlite refresh requires running API on 127.0.0.1:8080; "
                f"start it with `python tools/dev_runner.py api-run --reload`. detail: {exc}"
            )

    run_cmd(
        [
            "psql",
            db_url,
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SELECT fn_refresh_diabetes_risk_snapshot();",
        ]
    )
    run_cmd(
        [
            "psql",
            db_url,
            "-v",
            "ON_ERROR_STOP=1",
            "-c",
            "SELECT person_id, full_name, risk_tier, risk_score, next_action "
            "FROM vw_diabetes_followup_queue LIMIT 20;",
        ]
    )
    print("[ok] diabetes risk snapshot refreshed")


def ensure_venv() -> None:
    if not VENV_PYTHON.exists():
        print("[info] creating virtual environment")
        run_cmd([sys.executable, "-m", "venv", str(API_DIR / ".venv")], cwd=ROOT)


def cmd_api_install(_: argparse.Namespace) -> None:
    ensure_venv()
    run_cmd([str(VENV_PYTHON), "-m", "pip", "install", "--upgrade", "pip"], cwd=ROOT)
    run_cmd([str(VENV_PYTHON), "-m", "pip", "install", "-r", "requirements.txt"], cwd=API_DIR)

    env_file = API_DIR / ".env"
    env_example = API_DIR / ".env.example"
    if not env_file.exists() and env_example.exists():
        env_file.write_text(env_example.read_text(encoding="utf-8"), encoding="utf-8")
        print("[info] created api/.env from .env.example")

    print("[ok] api dependencies installed")


def cmd_api_run(args: argparse.Namespace) -> None:
    ensure_venv()
    uvicorn_bin = str(VENV_UVICORN if VENV_UVICORN.exists() else VENV_PYTHON)

    cmd = [uvicorn_bin]
    if uvicorn_bin.endswith("python.exe"):
        cmd.extend(["-m", "uvicorn"])

    cmd.extend(["app.main:app", "--host", args.host, "--port", str(args.port)])
    if args.reload:
        cmd.append("--reload")

    run_cmd(cmd, cwd=API_DIR)


def cmd_api_health(args: argparse.Namespace) -> None:
    deadline = time.time() + args.timeout
    last_error = None
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(args.url, timeout=2) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                print(f"[ok] {args.url} -> {resp.status} {body}")
                return
        except urllib.error.URLError as exc:
            last_error = exc
            time.sleep(0.8)

    raise SystemExit(f"health check failed: {last_error}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Project command runner")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init-db", help="Run bootstrap SQL scripts")
    p_init.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_init.set_defaults(func=cmd_init_db)

    p_bootstrap = sub.add_parser(
        "bootstrap-all",
        help="Run init-db, api-install, and run-dq in sequence",
    )
    p_bootstrap.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_bootstrap.set_defaults(func=cmd_bootstrap_all)

    p_queries = sub.add_parser("run-queries", help="Run query/demo SQL scripts")
    p_queries.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_queries.set_defaults(func=cmd_run_queries)

    p_dq = sub.add_parser("run-dq", help="Execute DQ rules and print recent results")
    p_dq.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_dq.set_defaults(func=cmd_run_dq)

    p_dq_latest = sub.add_parser("dq-latest", help="Print latest DQ results")
    p_dq_latest.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_dq_latest.set_defaults(func=cmd_dq_latest)

    p_term_open = sub.add_parser("term-review-open", help="List open terminology review tasks")
    p_term_open.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_term_open.set_defaults(func=cmd_term_review_open)

    p_empi_open = sub.add_parser("empi-review-open", help="List open EMPI review tasks")
    p_empi_open.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_empi_open.set_defaults(func=cmd_empi_review_open)

    p_status = sub.add_parser("status", help="Print DB/API operational summary")
    p_status.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_status.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_status.set_defaults(func=cmd_status)

    p_usecase_init = sub.add_parser("usecase-diabetes-init", help="Create diabetes usecase SQL objects")
    p_usecase_init.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_usecase_init.set_defaults(func=cmd_usecase_diabetes_init)

    p_usecase_refresh = sub.add_parser("usecase-diabetes-refresh", help="Refresh diabetes risk snapshot and show queue")
    p_usecase_refresh.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_usecase_refresh.set_defaults(func=cmd_usecase_diabetes_refresh)

    p_term_approve = sub.add_parser("term-approve", help="Approve a terminology review task via API")
    p_term_approve.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_term_approve.add_argument("--task-id", type=int, required=True)
    p_term_approve.add_argument("--reviewer", required=True)
    p_term_approve.add_argument("--concept-id", required=True)
    p_term_approve.add_argument("--mapping-type", required=True, choices=["exact", "narrow", "broad", "related"])
    p_term_approve.add_argument("--confidence", type=float, required=True)
    p_term_approve.set_defaults(func=cmd_term_approve)

    p_term_reject = sub.add_parser("term-reject", help="Reject a terminology review task via API")
    p_term_reject.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_term_reject.add_argument("--task-id", type=int, required=True)
    p_term_reject.add_argument("--reviewer", required=True)
    p_term_reject.add_argument("--note", default=None)
    p_term_reject.set_defaults(func=cmd_term_reject)

    p_empi_link = sub.add_parser("empi-link", help="Approve EMPI task and link to existing person via API")
    p_empi_link.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_empi_link.add_argument("--task-id", type=int, required=True)
    p_empi_link.add_argument("--reviewer", required=True)
    p_empi_link.set_defaults(func=cmd_empi_link)

    p_empi_create = sub.add_parser("empi-create-person", help="Approve EMPI task and create new person via API")
    p_empi_create.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_empi_create.add_argument("--task-id", type=int, required=True)
    p_empi_create.add_argument("--reviewer", required=True)
    p_empi_create.set_defaults(func=cmd_empi_create_person)

    p_auto = sub.add_parser(
        "review-auto",
        help="Auto-process low-risk review tasks with thresholds",
    )
    p_auto.add_argument("--db-url", default=DEFAULT_DB_URL)
    p_auto.add_argument("--api-base", default="http://127.0.0.1:8080")
    p_auto.add_argument("--reviewer-term", required=True)
    p_auto.add_argument("--reviewer-empi", required=True)
    p_auto.add_argument("--term-min-confidence", type=float, default=0.98)
    p_auto.add_argument("--empi-min-score", type=float, default=0.85)
    p_auto.add_argument("--limit", type=int, default=50)
    p_auto.add_argument("--auto-create-no-candidate", action="store_true")
    p_auto.add_argument("--dry-run", action="store_true")
    p_auto.set_defaults(func=cmd_review_auto)

    p_install = sub.add_parser("api-install", help="Create venv and install API deps")
    p_install.set_defaults(func=cmd_api_install)

    p_run = sub.add_parser("api-run", help="Run FastAPI service")
    p_run.add_argument("--host", default="127.0.0.1")
    p_run.add_argument("--port", type=int, default=8080)
    p_run.add_argument("--reload", action="store_true")
    p_run.set_defaults(func=cmd_api_run)

    p_health = sub.add_parser("api-health", help="Check API health endpoint")
    p_health.add_argument("--url", default="http://127.0.0.1:8080/healthz")
    p_health.add_argument("--timeout", type=int, default=20)
    p_health.set_defaults(func=cmd_api_health)

    return parser


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()

