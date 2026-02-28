from __future__ import annotations

import datetime as dt
import hashlib

from fastapi import APIRouter, Query

from app.db.session import get_conn, is_sqlite_backend


router = APIRouter(prefix='/usecases', tags=['usecases'])


def _age_from_birth_date(birth_date: str | None) -> int | None:
    if not birth_date:
        return None
    try:
        b = dt.date.fromisoformat(birth_date)
    except ValueError:
        return None
    today = dt.date.today()
    return today.year - b.year - ((today.month, today.day) < (b.month, b.day))


def _calc_risk(age_years: int | None, glucose: float | None, htn: int, creatinine: float | None) -> tuple[float, str, str, str]:
    score = 0.0

    g = glucose or 0.0
    if g >= 11.1:
        score += 40
    elif g >= 8.0:
        score += 25
    elif g >= 7.0:
        score += 10

    a = age_years or 0
    if a >= 65:
        score += 20
    elif a >= 50:
        score += 10

    if htn == 1:
        score += 15

    c = creatinine or 0.0
    if c >= 110:
        score += 15

    if score >= 60:
        tier = 'high'
        action = 'follow-up within 7 days + medication review'
    elif score >= 35:
        tier = 'medium'
        action = 'follow-up within 30 days + lifestyle intervention'
    else:
        tier = 'low'
        action = 'routine follow-up within 90 days'

    reasons: list[str] = []
    if g >= 8.0:
        reasons.append('elevated glucose')
    if a >= 65:
        reasons.append('older age')
    if htn == 1:
        reasons.append('hypertension comorbidity')
    if c >= 110:
        reasons.append('possible renal risk')

    return score, tier, '; '.join(reasons), action


def _stable_mod_100(seed: str) -> int:
    h = hashlib.md5(seed.encode('utf-8')).hexdigest()[:8]
    return int(h, 16) % 100


def _sqlite_refresh_diabetes_risk() -> int:
    now = dt.datetime.now().replace(microsecond=0)
    as_of_time = now.isoformat(sep=' ')
    as_of_date = now.date()

    with get_conn() as conn:
        cur = conn.cursor()

        cur.execute(
            '''
            SELECT DISTINCT person_id
            FROM clinical_event
            WHERE (event_type = 'diagnosis' AND terminology = 'ICD-10' AND standard_code = 'E11.9')
               OR (event_type = 'lab_result' AND terminology = 'LOINC' AND standard_code = '1558-6' AND COALESCE(value_num, 0) >= 7.0)
            '''
        )
        cohort = [r[0] for r in cur.fetchall()]

        inserted = 0
        for person_id in cohort:
            cur.execute('SELECT birth_date FROM person_demographic WHERE person_id = ?', (person_id,))
            row = cur.fetchone()
            age_years = _age_from_birth_date(row[0] if row else None)

            cur.execute(
                '''
                SELECT value_num
                FROM clinical_event
                WHERE person_id = ? AND event_type = 'lab_result' AND terminology = 'LOINC' AND standard_code = '1558-6' AND value_num IS NOT NULL
                ORDER BY event_time DESC
                LIMIT 1
                ''',
                (person_id,),
            )
            row = cur.fetchone()
            glucose = float(row[0]) if row and row[0] is not None else None

            cur.execute(
                '''
                SELECT value_num
                FROM clinical_event
                WHERE person_id = ? AND event_type = 'lab_result' AND terminology = 'LOINC' AND standard_code = '2160-0' AND value_num IS NOT NULL
                ORDER BY event_time DESC
                LIMIT 1
                ''',
                (person_id,),
            )
            row = cur.fetchone()
            creatinine = float(row[0]) if row and row[0] is not None else None

            cur.execute(
                '''
                SELECT MAX(CASE WHEN standard_code = 'I10' THEN 1 ELSE 0 END)
                FROM clinical_event
                WHERE person_id = ? AND event_type = 'diagnosis' AND terminology = 'ICD-10'
                ''',
                (person_id,),
            )
            row = cur.fetchone()
            htn = int(row[0]) if row and row[0] is not None else 0

            score, tier, reason_text, next_action = _calc_risk(age_years, glucose, htn, creatinine)

            cur.execute(
                '''
                INSERT INTO usecase_diabetes_risk_snapshot(
                    person_id, as_of_time, age_years, recent_glucose, hypertension_flag, creatinine_umol,
                    risk_score, risk_tier, reason_text, next_action, model_version
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'rule_v1')
                ''',
                (person_id, as_of_time, age_years, glucose, htn, creatinine, score, tier, reason_text, next_action),
            )
            snapshot_id = int(cur.lastrowid)
            inserted += 1

            target_days = 7 if tier == 'high' else (30 if tier == 'medium' else 90)
            due_date = as_of_date + dt.timedelta(days=target_days)
            rand = _stable_mod_100(f'{person_id}-{as_of_date.isoformat()}')
            completed = (rand < 55) if tier == 'high' else ((rand < 70) if tier == 'medium' else (rand < 82))
            completed_at = None
            if completed:
                days_spent = (rand % target_days) + 1
                completed_at = min(dt.date.today(), as_of_date + dt.timedelta(days=days_spent)).isoformat()

            cur.execute(
                '''
                INSERT OR IGNORE INTO usecase_diabetes_followup_status(
                    person_id, snapshot_id, as_of_date, risk_tier, target_days, due_date, completed, completed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ''',
                (
                    person_id,
                    snapshot_id,
                    as_of_date.isoformat(),
                    tier,
                    target_days,
                    due_date.isoformat(),
                    1 if completed else 0,
                    completed_at,
                ),
            )

        conn.commit()
        return inserted


def _safe_scalar_sqlite(cur, sql: str, params: tuple[object, ...] = ()) -> int:
    cur.execute(sql, params)
    row = cur.fetchone()
    if row is None or row[0] is None:
        return 0
    return int(row[0])


def _safe_scalar_pg(conn, sql: str) -> int:
    with conn.cursor() as cur:
        cur.execute(sql)
        row = cur.fetchone()
        if row is None or row[0] is None:
            return 0
        return int(row[0])


@router.get('/semantic-layer-overview')
def get_semantic_layer_overview() -> dict[str, object]:
    if is_sqlite_backend():
        with get_conn() as conn:
            cur = conn.cursor()

            total_terms = _safe_scalar_sqlite(
                cur,
                "SELECT COUNT(*) FROM (SELECT DISTINCT terminology, standard_code FROM clinical_event WHERE terminology IS NOT NULL AND standard_code IS NOT NULL)",
            )
            mapped_terms = total_terms
            unresolved_terms = 0

            persons = _safe_scalar_sqlite(cur, 'SELECT COUNT(*) FROM person_master')
            encounters = _safe_scalar_sqlite(cur, 'SELECT COUNT(*) FROM encounter')
            events = _safe_scalar_sqlite(cur, 'SELECT COUNT(*) FROM clinical_event')

            graph_nodes = _safe_scalar_sqlite(cur, 'SELECT COUNT(*) FROM person_master') + total_terms
            graph_edges = events
            online_features = _safe_scalar_sqlite(cur, 'SELECT COUNT(DISTINCT person_id) FROM usecase_diabetes_risk_snapshot')

    else:
        with get_conn() as conn:
            total_terms = _safe_scalar_pg(
                conn,
                "SELECT COUNT(*) FROM term_source_code",
            )
            mapped_terms = _safe_scalar_pg(
                conn,
                "SELECT COUNT(*) FROM term_map WHERE status IN ('auto_mapped','manual_mapped')",
            )
            unresolved_terms = _safe_scalar_pg(
                conn,
                "SELECT COUNT(*) FROM term_map WHERE status = 'unresolved'",
            )

            persons = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM person_master")
            encounters = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM encounter")
            events = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM clinical_event")

            graph_nodes = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM kg_node")
            graph_edges = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM kg_edge")
            online_features = _safe_scalar_pg(conn, "SELECT COUNT(*) FROM feature_online_current")

    coverage = round((mapped_terms / total_terms) * 100, 2) if total_terms > 0 else 0.0

    return {
        'layer1_terminology': {
            'title': 'L1 术语映射层',
            'summary': 'ICD/LOINC/ATC 等编码标准化与语义归一',
            'metrics': {
                'total_terms': total_terms,
                'mapped_terms': mapped_terms,
                'unresolved_terms': unresolved_terms,
                'mapping_coverage_pct': coverage,
            },
        },
        'layer2_identity_event': {
            'title': 'L2 主索引与事件层',
            'summary': 'EMPI 融合患者身份，Encounter/Event 构建纵向时序',
            'metrics': {
                'persons': persons,
                'encounters': encounters,
                'events': events,
            },
        },
        'layer3_graph_feature': {
            'title': 'L3 图谱与特征层',
            'summary': '临床关系图谱与可复用特征服务 AI/决策支持',
            'metrics': {
                'graph_nodes': graph_nodes,
                'graph_edges': graph_edges,
                'online_features': online_features,
            },
        },
    }


@router.post('/diabetes/refresh')
def refresh_diabetes_risk() -> dict[str, object]:
    if is_sqlite_backend():
        count = _sqlite_refresh_diabetes_risk()
        return {'ok': True, 'refreshed_rows': int(count), 'backend': 'sqlite'}

    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute('SELECT fn_refresh_diabetes_risk_snapshot()')
            count = cur.fetchone()[0]
        conn.commit()

    return {'ok': True, 'refreshed_rows': int(count), 'backend': 'postgres'}


@router.get('/diabetes/queue')
def get_diabetes_queue(
    risk_tier: str | None = Query(default=None, pattern='^(high|medium|low)$'),
    limit: int = Query(default=200, ge=1, le=2000),
) -> list[dict[str, object]]:
    if is_sqlite_backend():
        where = ''
        params: list[object] = []
        if risk_tier:
            where = 'WHERE q.risk_tier = ?'
            params.append(risk_tier)
        params.append(limit)

        sql = f'''
        WITH latest AS (
            SELECT person_id, MAX(as_of_time) AS max_time
            FROM usecase_diabetes_risk_snapshot
            GROUP BY person_id
        ), latest_dept AS (
            SELECT e.person_id, COALESCE(NULLIF(e.department, ''), 'Unknown') AS department
            FROM encounter e
            WHERE e.admit_time = (
                SELECT MAX(e2.admit_time)
                FROM encounter e2
                WHERE e2.person_id = e.person_id
            )
        )
        SELECT
            q.person_id,
            pd.full_name,
            pd.gender,
            pd.birth_date,
            COALESCE(ld.department, 'Unknown') AS department,
            q.as_of_time,
            q.risk_score,
            q.risk_tier,
            q.reason_text,
            q.next_action,
            q.recent_glucose,
            q.creatinine_umol,
            q.hypertension_flag
        FROM usecase_diabetes_risk_snapshot q
        JOIN latest l ON l.person_id = q.person_id AND l.max_time = q.as_of_time
        LEFT JOIN person_demographic pd ON pd.person_id = q.person_id
        LEFT JOIN latest_dept ld ON ld.person_id = q.person_id
        {where}
        ORDER BY CASE q.risk_tier WHEN 'high' THEN 1 WHEN 'medium' THEN 2 ELSE 3 END, q.risk_score DESC
        LIMIT ?
        '''

        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(sql, params)
            rows = cur.fetchall()
    else:
        where = ''
        params = []
        if risk_tier:
            where = 'WHERE risk_tier = %s'
            params.append(risk_tier)

        params.append(limit)

        sql = f'''
        SELECT person_id, full_name, gender, birth_date, department, as_of_time, risk_score, risk_tier,
               reason_text, next_action, recent_glucose, creatinine_umol, hypertension_flag
        FROM vw_diabetes_followup_queue
        {where}
        ORDER BY CASE risk_tier WHEN 'high' THEN 1 WHEN 'medium' THEN 2 ELSE 3 END, risk_score DESC
        LIMIT %s
        '''

        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, params)
                rows = cur.fetchall()

    return [
        {
            'person_id': str(r[0]),
            'full_name': r[1],
            'gender': r[2],
            'birth_date': str(r[3]) if r[3] is not None else None,
            'department': r[4],
            'as_of_time': str(r[5]) if r[5] is not None else None,
            'risk_score': float(r[6]) if r[6] is not None else None,
            'risk_tier': r[7],
            'reason_text': r[8],
            'next_action': r[9],
            'recent_glucose': float(r[10]) if r[10] is not None else None,
            'creatinine_umol': float(r[11]) if r[11] is not None else None,
            'hypertension_flag': int(r[12]) if r[12] is not None else None,
        }
        for r in rows
    ]


@router.get('/diabetes/department-summary')
def get_diabetes_department_summary(limit: int = Query(default=12, ge=1, le=50)) -> list[dict[str, object]]:
    if is_sqlite_backend():
        sql = '''
        WITH q AS (
            WITH latest AS (
                SELECT person_id, MAX(as_of_time) AS max_time
                FROM usecase_diabetes_risk_snapshot
                GROUP BY person_id
            ), latest_dept AS (
                SELECT e.person_id, COALESCE(NULLIF(e.department, ''), 'Unknown') AS department
                FROM encounter e
                WHERE e.admit_time = (
                    SELECT MAX(e2.admit_time)
                    FROM encounter e2
                    WHERE e2.person_id = e.person_id
                )
            )
            SELECT COALESCE(ld.department, 'Unknown') AS department, s.risk_tier, s.risk_score
            FROM usecase_diabetes_risk_snapshot s
            JOIN latest l ON l.person_id = s.person_id AND l.max_time = s.as_of_time
            LEFT JOIN latest_dept ld ON ld.person_id = s.person_id
        )
        SELECT
            department,
            COUNT(*) AS total_count,
            SUM(CASE WHEN risk_tier = 'high' THEN 1 ELSE 0 END) AS high_count,
            ROUND(AVG(risk_score), 2) AS avg_risk_score
        FROM q
        GROUP BY department
        ORDER BY total_count DESC, high_count DESC
        LIMIT ?
        '''
        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(sql, (limit,))
            rows = cur.fetchall()
    else:
        sql = '''
        SELECT
            COALESCE(department, 'Unknown') AS department,
            COUNT(*) AS total_count,
            COUNT(*) FILTER (WHERE risk_tier = 'high') AS high_count,
            ROUND(AVG(risk_score), 2) AS avg_risk_score
        FROM vw_diabetes_followup_queue
        GROUP BY COALESCE(department, 'Unknown')
        ORDER BY total_count DESC, high_count DESC
        LIMIT %s
        '''

        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, (limit,))
                rows = cur.fetchall()

    return [
        {
            'department': r[0],
            'total_count': int(r[1]),
            'high_count': int(r[2]),
            'avg_risk_score': float(r[3]) if r[3] is not None else 0.0,
        }
        for r in rows
    ]


@router.get('/diabetes/followup-trend')
def get_diabetes_followup_trend(days: int = Query(default=30, ge=7, le=90)) -> list[dict[str, object]]:
    if is_sqlite_backend():
        sql = '''
        SELECT
            as_of_date,
            COUNT(*) AS due_count,
            SUM(CASE WHEN completed = 1 THEN 1 ELSE 0 END) AS completed_count,
            ROUND(SUM(CASE WHEN completed = 1 THEN 1.0 ELSE 0.0 END) / NULLIF(COUNT(*), 0), 4) AS completion_rate
        FROM usecase_diabetes_followup_status
        WHERE as_of_date >= date('now', '-' || (? - 1) || ' day')
          AND as_of_date <= date('now')
        GROUP BY as_of_date
        ORDER BY as_of_date
        '''
        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(sql, (days,))
            rows = cur.fetchall()
    else:
        sql = '''
        SELECT
            as_of_date,
            COUNT(*) AS due_count,
            COUNT(*) FILTER (WHERE completed = TRUE) AS completed_count,
            ROUND(
                COUNT(*) FILTER (WHERE completed = TRUE)::numeric / NULLIF(COUNT(*), 0),
                4
            ) AS completion_rate
        FROM usecase_diabetes_followup_status
        WHERE as_of_date >= CURRENT_DATE - (%s::INT - 1)
          AND as_of_date <= CURRENT_DATE
        GROUP BY as_of_date
        ORDER BY as_of_date
        '''

        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, (days,))
                rows = cur.fetchall()

    return [
        {
            'due_date': str(r[0]) if r[0] else None,
            'due_count': int(r[1]),
            'completed_count': int(r[2]),
            'completion_rate': float(r[3]) if r[3] is not None else 0.0,
        }
        for r in rows
    ]


@router.get('/details/terminology')
def get_terminology_details(limit: int = Query(default=50, ge=1, le=500)) -> list[dict[str, object]]:
    if is_sqlite_backend():
        sql = '''
        SELECT
            COALESCE(terminology, 'UNKNOWN') AS terminology,
            COALESCE(standard_code, 'N/A') AS standard_code,
            COUNT(*) AS event_count,
            MAX(event_time) AS last_seen
        FROM clinical_event
        GROUP BY COALESCE(terminology, 'UNKNOWN'), COALESCE(standard_code, 'N/A')
        ORDER BY event_count DESC, terminology, standard_code
        LIMIT ?
        '''
        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(sql, (limit,))
            rows = cur.fetchall()
    else:
        sql = '''
        SELECT
            COALESCE(c.terminology, 'UNKNOWN') AS terminology,
            COALESCE(c.standard_code, 'N/A') AS standard_code,
            COUNT(e.event_id) AS event_count,
            MAX(e.event_time) AS last_seen
        FROM clinical_event e
        LEFT JOIN term_standard_concept c ON c.concept_id = e.concept_id
        GROUP BY COALESCE(c.terminology, 'UNKNOWN'), COALESCE(c.standard_code, 'N/A')
        ORDER BY event_count DESC, terminology, standard_code
        LIMIT %s
        '''
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, (limit,))
                rows = cur.fetchall()

    return [
        {
            'terminology': r[0],
            'standard_code': r[1],
            'event_count': int(r[2]),
            'last_seen': str(r[3]) if r[3] is not None else None,
        }
        for r in rows
    ]


@router.get('/details/events')
def get_event_details(limit: int = Query(default=80, ge=1, le=500)) -> list[dict[str, object]]:
    if is_sqlite_backend():
        sql = '''
        SELECT
            e.event_id,
            e.person_id,
            COALESCE(pd.full_name, 'Unknown') AS full_name,
            COALESCE(en.department, 'Unknown') AS department,
            e.event_type,
            e.event_time,
            COALESCE(e.terminology, 'UNKNOWN') AS terminology,
            COALESCE(e.standard_code, 'N/A') AS standard_code,
            e.value_num,
            e.value_text
        FROM clinical_event e
        LEFT JOIN person_demographic pd ON pd.person_id = e.person_id
        LEFT JOIN encounter en ON en.encounter_id = e.encounter_id
        ORDER BY e.event_time DESC
        LIMIT ?
        '''
        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(sql, (limit,))
            rows = cur.fetchall()
    else:
        sql = '''
        SELECT
            e.event_id,
            e.person_id,
            COALESCE(pd.full_name, 'Unknown') AS full_name,
            COALESCE(en.department, 'Unknown') AS department,
            e.event_type,
            e.event_time,
            COALESCE(c.terminology, 'UNKNOWN') AS terminology,
            COALESCE(c.standard_code, 'N/A') AS standard_code,
            e.value_num,
            e.value_text
        FROM clinical_event e
        LEFT JOIN person_demographic pd ON pd.person_id = e.person_id
        LEFT JOIN encounter en ON en.encounter_id = e.encounter_id
        LEFT JOIN term_standard_concept c ON c.concept_id = e.concept_id
        ORDER BY e.event_time DESC
        LIMIT %s
        '''
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, (limit,))
                rows = cur.fetchall()

    return [
        {
            'event_id': str(r[0]),
            'person_id': str(r[1]),
            'full_name': r[2],
            'department': r[3],
            'event_type': r[4],
            'event_time': str(r[5]) if r[5] is not None else None,
            'terminology': r[6],
            'standard_code': r[7],
            'value_num': float(r[8]) if r[8] is not None else None,
            'value_text': r[9],
        }
        for r in rows
    ]


@router.get('/details/graph-features')
def get_graph_feature_details(limit: int = Query(default=50, ge=1, le=500)) -> dict[str, object]:
    if is_sqlite_backend():
        # Graph edge samples are synthesized from event facts in SQLite demo mode.
        edge_sql = '''
        SELECT
            e.person_id AS src,
            COALESCE(e.terminology, 'UNKNOWN') || ':' || COALESCE(e.standard_code, 'N/A') AS dst,
            CASE e.event_type
                WHEN 'diagnosis' THEN 'has_diagnosis'
                WHEN 'lab_result' THEN 'has_lab_result'
                WHEN 'medication_order' THEN 'received_drug'
                ELSE 'related_to'
            END AS relation_type,
            e.event_time
        FROM clinical_event e
        ORDER BY e.event_time DESC
        LIMIT ?
        '''
        feature_sql = '''
        SELECT person_id, risk_score, risk_tier, as_of_time
        FROM usecase_diabetes_risk_snapshot
        ORDER BY as_of_time DESC
        LIMIT ?
        '''
        with get_conn() as conn:
            cur = conn.cursor()
            cur.execute(edge_sql, (limit,))
            edge_rows = cur.fetchall()
            cur.execute(feature_sql, (limit,))
            feature_rows = cur.fetchall()

        edge_samples = [
            {
                'src': str(r[0]),
                'dst': r[1],
                'relation_type': r[2],
                'event_time': str(r[3]) if r[3] is not None else None,
            }
            for r in edge_rows
        ]
        feature_samples = [
            {
                'entity_id': str(r[0]),
                'feature_name': 'diabetes_risk_score',
                'feature_value_num': float(r[1]) if r[1] is not None else None,
                'feature_value_text': r[2],
                'as_of_time': str(r[3]) if r[3] is not None else None,
            }
            for r in feature_rows
        ]
    else:
        edge_sql = '''
        SELECT
            ks.node_key AS src,
            kd.node_key AS dst,
            e.relation_type,
            e.valid_time
        FROM kg_edge e
        JOIN kg_node ks ON ks.node_id = e.src_node_id
        JOIN kg_node kd ON kd.node_id = e.dst_node_id
        ORDER BY e.valid_time DESC
        LIMIT %s
        '''
        feature_sql = '''
        SELECT feature_name, entity_id, feature_value_num, feature_value_text, as_of_time
        FROM feature_online_current
        ORDER BY updated_at DESC
        LIMIT %s
        '''
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(edge_sql, (limit,))
                edge_rows = cur.fetchall()
                cur.execute(feature_sql, (limit,))
                feature_rows = cur.fetchall()

        edge_samples = [
            {
                'src': str(r[0]),
                'dst': str(r[1]),
                'relation_type': r[2],
                'event_time': str(r[3]) if r[3] is not None else None,
            }
            for r in edge_rows
        ]
        feature_samples = [
            {
                'feature_name': r[0],
                'entity_id': str(r[1]),
                'feature_value_num': float(r[2]) if r[2] is not None else None,
                'feature_value_text': r[3],
                'as_of_time': str(r[4]) if r[4] is not None else None,
            }
            for r in feature_rows
        ]

    return {
        'edge_samples': edge_samples,
        'feature_samples': feature_samples,
    }
