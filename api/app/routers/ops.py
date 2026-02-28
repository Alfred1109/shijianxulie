from fastapi import APIRouter

from app.db.session import get_conn
from app.schemas import (
    ActionResult,
    EmpiActionRequest,
    EmpiReviewTaskView,
    TermApproveRequest,
    TermRejectRequest,
    TermReviewTaskView,
)


router = APIRouter(prefix='/ops', tags=['ops'])


@router.get('/review/terms/open', response_model=list[TermReviewTaskView])
def get_open_term_review_tasks() -> list[TermReviewTaskView]:
    sql = '''
    SELECT trt.task_id, sc.source_system, sc.domain, sc.local_code, sc.local_name, trt.status, trt.opened_at
    FROM term_review_task trt
    JOIN term_source_code sc ON sc.source_code_id = trt.source_code_id
    WHERE trt.status = 'open'
    ORDER BY trt.opened_at ASC
    '''
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(sql)
            rows = cur.fetchall()

    return [
        TermReviewTaskView(
            task_id=r[0],
            source_system=r[1],
            domain=r[2],
            local_code=r[3],
            local_name=r[4],
            status=r[5],
            opened_at=r[6],
        )
        for r in rows
    ]


@router.post('/review/terms/{task_id}/approve', response_model=ActionResult)
def approve_term_task(task_id: int, payload: TermApproveRequest) -> ActionResult:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT fn_term_review_approve(
                    p_task_id := %s,
                    p_reviewer := %s,
                    p_concept_id := %s,
                    p_mapping_type := %s::mapping_type,
                    p_confidence := %s
                )
                ''',
                (task_id, payload.reviewer, str(payload.concept_id), payload.mapping_type, payload.confidence),
            )
        conn.commit()

    return ActionResult(ok=True, detail=f'term task {task_id} approved')


@router.post('/review/terms/{task_id}/reject', response_model=ActionResult)
def reject_term_task(task_id: int, payload: TermRejectRequest) -> ActionResult:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT fn_term_review_reject(
                    p_task_id := %s,
                    p_reviewer := %s,
                    p_note := %s
                )
                ''',
                (task_id, payload.reviewer, payload.note),
            )
        conn.commit()

    return ActionResult(ok=True, detail=f'term task {task_id} rejected')


@router.get('/review/empi/open', response_model=list[EmpiReviewTaskView])
def get_open_empi_review_tasks() -> list[EmpiReviewTaskView]:
    sql = '''
    SELECT task_id, stg_id, candidate_person_id, suggested_score, task_status, priority, opened_at
    FROM empi_review_task
    WHERE task_status = 'open'
    ORDER BY opened_at ASC
    '''
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(sql)
            rows = cur.fetchall()

    return [
        EmpiReviewTaskView(
            task_id=r[0],
            stg_id=r[1],
            candidate_person_id=r[2],
            suggested_score=float(r[3]) if r[3] is not None else None,
            task_status=r[4],
            priority=r[5],
            opened_at=r[6],
        )
        for r in rows
    ]


@router.post('/review/empi/{task_id}/link', response_model=ActionResult)
def link_empi_task(task_id: int, payload: EmpiActionRequest) -> ActionResult:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT fn_empi_review_link(
                    p_task_id := %s,
                    p_reviewer := %s
                )
                ''',
                (task_id, payload.reviewer),
            )
        conn.commit()

    return ActionResult(ok=True, detail=f'empi task {task_id} linked to existing person')


@router.post('/review/empi/{task_id}/create-person', response_model=ActionResult)
def create_person_from_empi_task(task_id: int, payload: EmpiActionRequest) -> ActionResult:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT fn_empi_review_create_person(
                    p_task_id := %s,
                    p_reviewer := %s
                )
                ''',
                (task_id, payload.reviewer),
            )
            created_person_id = cur.fetchone()[0]
        conn.commit()

    return ActionResult(ok=True, detail=f'empi task {task_id} created person {created_person_id}')


@router.post('/dq/run', response_model=ActionResult)
def run_dq_rules() -> ActionResult:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute('SELECT fn_run_dq_rules()')
        conn.commit()

    return ActionResult(ok=True, detail='dq rules executed')
