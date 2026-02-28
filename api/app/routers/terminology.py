from fastapi import APIRouter, Query

from app.db.session import get_conn
from app.schemas import TermMapView


router = APIRouter(prefix='/terminology', tags=['terminology'])


@router.get('/mappings', response_model=list[TermMapView])
def get_term_mappings(status: str | None = Query(default=None), domain: str | None = Query(default=None)) -> list[TermMapView]:
    clauses = []
    params: list[object] = []

    if status:
        clauses.append('tm.status = %s')
        params.append(status)
    if domain:
        clauses.append('sc.domain = %s')
        params.append(domain)

    where_sql = ''
    if clauses:
        where_sql = 'WHERE ' + ' AND '.join(clauses)

    sql = f'''
    SELECT
        sc.source_system,
        sc.domain,
        sc.local_code,
        sc.local_name,
        tm.status::text AS status,
        tm.confidence,
        c.terminology,
        c.standard_code,
        c.standard_name
    FROM term_map tm
    JOIN term_source_code sc ON sc.source_code_id = tm.source_code_id
    LEFT JOIN term_standard_concept c ON c.concept_id = tm.concept_id
    {where_sql}
    ORDER BY sc.domain, sc.local_name
    '''

    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            rows = cur.fetchall()

    return [
        TermMapView(
            source_system=r[0],
            domain=r[1],
            local_code=r[2],
            local_name=r[3],
            status=r[4],
            confidence=float(r[5]),
            terminology=r[6],
            standard_code=r[7],
            standard_name=r[8],
        )
        for r in rows
    ]
