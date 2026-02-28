from datetime import datetime, date
from uuid import UUID

from pydantic import BaseModel, Field


class TermMapView(BaseModel):
    source_system: str
    domain: str
    local_code: str | None
    local_name: str
    status: str
    confidence: float
    terminology: str | None
    standard_code: str | None
    standard_name: str | None


class PatientIdentityView(BaseModel):
    source_system: str
    source_patient_id: str
    id_type: str
    id_value: str


class PatientSummary(BaseModel):
    person_id: UUID
    full_name: str | None
    gender: str | None
    birth_date: date | None
    identities: list[PatientIdentityView]


class ClinicalEventView(BaseModel):
    event_id: UUID
    encounter_id: UUID
    event_type: str
    event_time: datetime
    terminology: str | None
    standard_code: str | None
    standard_name: str | None
    value_num: float | None
    value_text: str | None
    unit: str | None


class FeatureOnlineView(BaseModel):
    feature_name: str
    entity_id: UUID
    as_of_time: datetime
    feature_value_num: float | None
    feature_value_text: str | None


class TermReviewTaskView(BaseModel):
    task_id: int
    source_system: str
    domain: str
    local_code: str | None
    local_name: str
    status: str
    opened_at: datetime


class EmpiReviewTaskView(BaseModel):
    task_id: int
    stg_id: int
    candidate_person_id: UUID | None
    suggested_score: float | None
    task_status: str
    priority: str
    opened_at: datetime


class TermApproveRequest(BaseModel):
    reviewer: str = Field(min_length=1)
    concept_id: UUID
    mapping_type: str
    confidence: float = Field(ge=0, le=1)


class TermRejectRequest(BaseModel):
    reviewer: str = Field(min_length=1)
    note: str | None = None


class EmpiActionRequest(BaseModel):
    reviewer: str = Field(min_length=1)


class ActionResult(BaseModel):
    ok: bool
    detail: str
