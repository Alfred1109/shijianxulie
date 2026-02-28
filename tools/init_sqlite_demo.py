#!/usr/bin/env python3
from __future__ import annotations

import argparse
import datetime as dt
import sqlite3
import uuid
from pathlib import Path


def sqlite_path_from_dsn(dsn: str, project_root: Path) -> Path:
    if not dsn.startswith('sqlite:///'):
        raise SystemExit('Only sqlite:/// DSN is supported by this script')
    raw = dsn[len('sqlite:///') :]
    p = Path(raw)
    if p.is_absolute():
        return p
    api_dir = project_root / 'api'
    return (api_dir / p).resolve()


def connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    conn.execute('PRAGMA foreign_keys = ON')
    return conn


def init_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        '''
CREATE TABLE IF NOT EXISTS person_master (
    person_id TEXT PRIMARY KEY
);

CREATE TABLE IF NOT EXISTS person_demographic (
    person_id TEXT PRIMARY KEY,
    full_name TEXT,
    gender TEXT,
    birth_date TEXT,
    phone TEXT,
    address TEXT
);

CREATE TABLE IF NOT EXISTS encounter (
    encounter_id TEXT PRIMARY KEY,
    person_id TEXT NOT NULL,
    department TEXT,
    admit_time TEXT,
    FOREIGN KEY (person_id) REFERENCES person_master(person_id)
);

CREATE TABLE IF NOT EXISTS clinical_event (
    event_id TEXT PRIMARY KEY,
    encounter_id TEXT,
    person_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    event_time TEXT NOT NULL,
    terminology TEXT,
    standard_code TEXT,
    value_num REAL,
    value_text TEXT,
    FOREIGN KEY (person_id) REFERENCES person_master(person_id)
);

CREATE TABLE IF NOT EXISTS usecase_diabetes_risk_snapshot (
    snapshot_id INTEGER PRIMARY KEY AUTOINCREMENT,
    person_id TEXT NOT NULL,
    as_of_time TEXT NOT NULL,
    age_years INTEGER,
    recent_glucose REAL,
    hypertension_flag INTEGER NOT NULL DEFAULT 0,
    creatinine_umol REAL,
    risk_score REAL NOT NULL,
    risk_tier TEXT NOT NULL,
    reason_text TEXT,
    next_action TEXT,
    model_version TEXT NOT NULL DEFAULT 'rule_v1',
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    FOREIGN KEY (person_id) REFERENCES person_master(person_id)
);

CREATE TABLE IF NOT EXISTS usecase_diabetes_followup_status (
    followup_id INTEGER PRIMARY KEY AUTOINCREMENT,
    person_id TEXT NOT NULL,
    snapshot_id INTEGER NOT NULL,
    as_of_date TEXT NOT NULL,
    risk_tier TEXT NOT NULL,
    target_days INTEGER NOT NULL,
    due_date TEXT NOT NULL,
    completed INTEGER NOT NULL DEFAULT 0,
    completed_at TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE (person_id, as_of_date),
    FOREIGN KEY (person_id) REFERENCES person_master(person_id),
    FOREIGN KEY (snapshot_id) REFERENCES usecase_diabetes_risk_snapshot(snapshot_id)
);

CREATE INDEX IF NOT EXISTS idx_event_person_time ON clinical_event(person_id, event_time DESC);
CREATE INDEX IF NOT EXISTS idx_followup_due ON usecase_diabetes_followup_status(due_date, completed);
'''
    )
    conn.commit()


def seed_demo_data(conn: sqlite3.Connection) -> None:
    cur = conn.cursor()
    cur.execute('SELECT COUNT(*) FROM person_master')
    if int(cur.fetchone()[0]) > 0:
        return

    p1 = str(uuid.uuid4())
    p2 = str(uuid.uuid4())
    p3 = str(uuid.uuid4())

    now = dt.datetime.now()
    t1 = (now - dt.timedelta(days=1)).isoformat(timespec='seconds')
    t2 = (now - dt.timedelta(days=2)).isoformat(timespec='seconds')

    cur.executemany('INSERT INTO person_master(person_id) VALUES (?)', [(p1,), (p2,), (p3,)])
    cur.executemany(
        'INSERT INTO person_demographic(person_id, full_name, gender, birth_date, phone, address) VALUES (?,?,?,?,?,?)',
        [
            (p1, '张三', 'M', '1985-02-01', '13800001111', 'Shanghai Pudong'),
            (p2, '李四', 'F', '1979-07-20', '13900002222', 'Shanghai Minhang'),
            (p3, '王五', 'M', '1963-03-12', '13700003333', 'Shanghai Xuhui'),
        ],
    )

    e1 = str(uuid.uuid4())
    e2 = str(uuid.uuid4())
    e3 = str(uuid.uuid4())
    cur.executemany(
        'INSERT INTO encounter(encounter_id, person_id, department, admit_time) VALUES (?,?,?,?)',
        [
            (e1, p1, 'Endocrinology', t1),
            (e2, p2, 'Cardiology', t2),
            (e3, p3, 'Nephrology', t1),
        ],
    )

    events = [
        (str(uuid.uuid4()), e1, p1, 'diagnosis', t1, 'ICD-10', 'E11.9', None, '2型糖尿病'),
        (str(uuid.uuid4()), e1, p1, 'lab_result', t1, 'LOINC', '1558-6', 8.7, None),
        (str(uuid.uuid4()), e1, p1, 'lab_result', t1, 'LOINC', '2160-0', 89, None),
        (str(uuid.uuid4()), e2, p2, 'diagnosis', t2, 'ICD-10', 'I10', None, '高血压'),
        (str(uuid.uuid4()), e2, p2, 'lab_result', t2, 'LOINC', '1558-6', 7.6, None),
        (str(uuid.uuid4()), e3, p3, 'diagnosis', t1, 'ICD-10', 'E11.9', None, '2型糖尿病'),
        (str(uuid.uuid4()), e3, p3, 'diagnosis', t1, 'ICD-10', 'I10', None, '高血压'),
        (str(uuid.uuid4()), e3, p3, 'lab_result', t1, 'LOINC', '1558-6', 11.6, None),
        (str(uuid.uuid4()), e3, p3, 'lab_result', t1, 'LOINC', '2160-0', 132, None),
    ]
    cur.executemany(
        'INSERT INTO clinical_event(event_id, encounter_id, person_id, event_type, event_time, terminology, standard_code, value_num, value_text) VALUES (?,?,?,?,?,?,?,?,?)',
        events,
    )
    conn.commit()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--db-url', required=True)
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[1]
    db_path = sqlite_path_from_dsn(args.db_url, root)
    conn = connect(db_path)
    try:
        init_schema(conn)
        seed_demo_data(conn)
    finally:
        conn.close()

    print(f'[ok] sqlite demo initialized: {db_path}')


if __name__ == '__main__':
    main()
