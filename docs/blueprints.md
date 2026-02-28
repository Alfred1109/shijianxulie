# Deployment Blueprints

## 1) Single Hospital Blueprint

### Scope
- One hospital, intra-hospital data integration.
- Primary objective: improve clinical quality and operational efficiency.

### Recommended stack
- Ingestion: CDC + batch ETL from HIS/LIS/PACS/CPOE.
- Storage: PostgreSQL + object storage for archive.
- Semantic layer: terminology + EMPI + encounter/event.
- Serving: BI dashboard + CDS API + feature online read.

### Core deliverables (first 3 months)
- ICD/LOINC/ATC mapping coverage >= 80% for high-volume terms.
- EMPI deterministic linking for strong IDs.
- Event timeline for top 3 departments.
- 2 production features (e.g., glucose risk and diabetes flag).

### KPIs
- mapping unresolved ratio
- EMPI duplicate patient ratio
- event ingestion latency
- model feature freshness

## 2) Hospital Group Blueprint

### Scope
- Multi-campus/group deployment with shared governance.
- Primary objective: standardization + cross-hospital coordination.

### Architecture additions
- Central metadata and terminology governance center.
- Multi-tenant logical isolation for member hospitals.
- Federated analytics over member instances.
- Shared reviewer workflows for term/EMPI adjudication.

### Rollout strategy
1. Start with one anchor hospital model.
2. Replicate canonical model to member hospitals.
3. Enable cross-site cohort and referral timeline.
4. Standardize DQ and SLA contracts at group level.

### KPIs
- cross-site identity linkage accuracy
- inter-hospital encounter continuity ratio
- standard concept reuse ratio
- reviewer backlog and SLA

## 3) Regional Blueprint

### Scope
- Cross-organization regional network with regulatory constraints.
- Primary objective: public health coordination + continuity of care.

### Architecture additions
- Data-in-place federation (data does not leave institution by default).
- Privacy-preserving analytics and federated training.
- Region-wide event index + consent and purpose control.
- Unified emergency and chronic-disease pathways.

### Governance focus
- consent traceability
- access purpose binding
- institution-level policy enforcement
- external audit readiness

### KPIs
- referral completion time
- chronic follow-up adherence
- emergency pathway time-to-intervention
- policy violation rate

## Maturity Path (Common)

1. Foundation: source onboarding, canonical model, quality gates.
2. Semantics: terminology + EMPI + event normalization.
3. Intelligence: graph + features + CDS/AI services.
4. Regionalization: federation, privacy computing, policy automation.
