from uuid import UUID

from fastapi import APIRouter

from app.db.session import get_conn
from app.schemas import FeatureOnlineView


router = APIRouter(prefix='/features', tags=['features'])


@router.get('/online/{entity_id}', response_model=list[FeatureOnlineView])
def get_online_features(entity_id: UUID) -> list[FeatureOnlineView]:
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                '''
                SELECT feature_name, entity_id, as_of_time, feature_value_num, feature_value_text
                FROM feature_online_current
                WHERE entity_id = %s
                ORDER BY feature_name
                ''',
                (str(entity_id),),
            )
            rows = cur.fetchall()

    return [
        FeatureOnlineView(
            feature_name=r[0],
            entity_id=r[1],
            as_of_time=r[2],
            feature_value_num=float(r[3]) if r[3] is not None else None,
            feature_value_text=r[4],
        )
        for r in rows
    ]
