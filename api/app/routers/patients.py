from uuid import UUID

from fastapi import APIRouter, HTTPException

from app.db.session import get_conn
from app.schemas import ClinicalEventView, PatientIdentityView, PatientSummary


router = APIRouter(prefix='/patients', tags=['patients'])


@router.get('/{person_id}', response_model=PatientSummary)
def get_patient_summary(person_id: UUID) -> PatientSummary:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT pd.full_name, pd.gender, pd.birth_date
                FROM person_master p
                LEFT JOIN person_demographic pd ON pd.person_id = p.person_id
                WHERE p.person_id = %s
                ''',
                (str(person_id),),
            )
            row = cur.fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail='person not found')

            cur.execute(
                '''
                SELECT source_system, source_patient_id, id_type::text, id_value
                FROM person_identity
                WHERE person_id = %s
                ORDER BY source_system, source_patient_id
                ''',
                (str(person_id),),
            )
            id_rows = cur.fetchall()

    identities = [
        PatientIdentityView(
            source_system=r[0],
            source_patient_id=r[1],
            id_type=r[2],
            id_value=r[3],
        )
        for r in id_rows
    ]

    return PatientSummary(
        person_id=person_id,
        full_name=row[0],
        gender=row[1],
        birth_date=row[2],
        identities=identities,
    )


@router.get('/{person_id}/timeline', response_model=list[ClinicalEventView])
def get_patient_timeline(person_id: UUID, limit: int = 200) -> list[ClinicalEventView]:
    safe_limit = max(1, min(limit, 1000))

    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT
                    e.event_id,
                    e.encounter_id,
                    e.event_type,
                    e.event_time,
                    c.terminology,
                    c.standard_code,
                    c.standard_name,
                    e.value_num,
                    e.value_text,
                    e.unit
                FROM clinical_event e
                LEFT JOIN term_standard_concept c ON c.concept_id = e.concept_id
                WHERE e.person_id = %s
                ORDER BY e.event_time DESC
                LIMIT %s
                ''',
                (str(person_id), safe_limit),
            )
            rows = cur.fetchall()

    return [
        ClinicalEventView(
            event_id=r[0],
            encounter_id=r[1],
            event_type=r[2],
            event_time=r[3],
            terminology=r[4],
            standard_code=r[5],
            standard_name=r[6],
            value_num=float(r[7]) if r[7] is not None else None,
            value_text=r[8],
            unit=r[9],
        )
        for r in rows
    ]
