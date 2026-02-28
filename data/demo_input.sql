BEGIN;

-- Patients from two systems that should converge via EMPI
INSERT INTO stg_patient_identity
(source_system, source_patient_id, id_type, id_value, patient_name, patient_name_pinyin, gender, birth_date, phone, address)
VALUES
('HIS_A', 'P10001', 'national_id', '310101198502010011', '张三', 'zhang san', 'M', DATE '1985-02-01', '13800001111', 'Shanghai Pudong'),
('LIS_A', 'L77881', 'national_id', '310101198502010011', '张三', 'zhang san', 'M', DATE '1985-02-01', '13800001111', 'Shanghai Pudong'),
('HIS_A', 'P10002', 'hospital_mrn', 'MRN-9981', '李四', 'li si', 'F', DATE '1979-07-20', '13900002222', 'Shanghai Minhang');

INSERT INTO stg_encounter
(source_system, source_encounter_id, source_patient_id, encounter_class, admit_time, discharge_time, department, attending_physician)
VALUES
('HIS_A', 'E-OP-0001', 'P10001', 'outpatient', '2026-02-20 09:10+08', '2026-02-20 10:05+08', 'Endocrinology', 'Dr.Wang'),
('HIS_A', 'E-OP-0002', 'P10002', 'outpatient', '2026-02-21 13:00+08', '2026-02-21 13:45+08', 'Cardiology', 'Dr.Zhao');

INSERT INTO stg_diagnosis
(source_system, source_encounter_id, source_patient_id, diag_local_code, diag_local_name, diag_time, clinician)
VALUES
('HIS_A', 'E-OP-0001', 'P10001', 'DIA1001', '2型糖尿病', '2026-02-20 09:50+08', 'Dr.Wang'),
('HIS_A', 'E-OP-0002', 'P10002', 'DIA2001', '高血压', '2026-02-21 13:20+08', 'Dr.Zhao');

INSERT INTO stg_lab_result
(source_system, source_encounter_id, source_patient_id, lab_local_code, lab_local_name, result_value, unit, specimen_time, result_time)
VALUES
('LIS_A', 'E-OP-0001', 'L77881', 'LAB1001', '血清肌酐', 89, 'umol/L', '2026-02-20 09:20+08', '2026-02-20 09:45+08'),
('LIS_A', 'E-OP-0001', 'L77881', 'LAB1002', '血糖', 8.7, 'mmol/L', '2026-02-20 09:20+08', '2026-02-20 09:46+08');

INSERT INTO stg_medication_order
(source_system, source_encounter_id, source_patient_id, med_local_code, med_local_name, dose, route, frequency, order_time)
VALUES
('CPOE_A', 'E-OP-0001', 'P10001', 'MED1001', '二甲双胍片', '500mg', 'PO', 'BID', '2026-02-20 09:55+08'),
('CPOE_A', 'E-OP-0002', 'P10002', 'MED1002', '雷米普利', '5mg', 'PO', 'QD', '2026-02-21 13:30+08');

COMMIT;
