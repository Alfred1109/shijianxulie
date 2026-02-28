BEGIN;

-- Minimal reference concepts for demo
INSERT INTO term_standard_concept (terminology, standard_code, standard_name, domain, version_tag, valid_from)
VALUES
('ICD-10', 'E11.9', 'Type 2 diabetes mellitus without complications', 'diagnosis', '2026A', DATE '2026-01-01'),
('ICD-10', 'I10', 'Essential (primary) hypertension', 'diagnosis', '2026A', DATE '2026-01-01'),
('LOINC', '2160-0', 'Creatinine [Mass/volume] in Serum or Plasma', 'lab', '2026A', DATE '2026-01-01'),
('LOINC', '1558-6', 'Glucose [Mass/volume] in Serum or Plasma', 'lab', '2026A', DATE '2026-01-01'),
('ATC', 'A10BA02', 'Metformin', 'medication', '2026A', DATE '2026-01-01'),
('ATC', 'C09AA05', 'Ramipril', 'medication', '2026A', DATE '2026-01-01'),
('SNOMEDCT', '44054006', 'Diabetes mellitus type 2', 'diagnosis', '2026A', DATE '2026-01-01')
ON CONFLICT DO NOTHING;

-- Seed source term dictionary entries
INSERT INTO term_source_code (source_system, domain, local_code, local_name)
VALUES
('HIS_A', 'diagnosis', 'DIA1001', '2型糖尿病'),
('HIS_A', 'diagnosis', 'DIA2001', '高血压'),
('LIS_A', 'lab', 'LAB1001', '血清肌酐'),
('LIS_A', 'lab', 'LAB1002', '血糖'),
('CPOE_A', 'medication', 'MED1001', '二甲双胍片'),
('CPOE_A', 'medication', 'MED1002', '雷米普利')
ON CONFLICT DO NOTHING;

COMMIT;
