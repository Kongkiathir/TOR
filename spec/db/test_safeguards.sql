-- =============================================================================
-- FNMS — ชุดทดสอบข้อบังคับทางกฎหมายที่ระดับฐานข้อมูล
--
-- ทดสอบว่า "สิ่งที่ห้ามทำ ทำไม่ได้จริง" ตามหลักการ AC-5 ใน docs/20-acceptance.md
-- ครอบคลุมกรณีทดสอบ PG-2, PG-9, PG-10 และข้อบังคับสำคัญอื่น
--
-- วิธีใช้:  psql -d fnms -v ON_ERROR_STOP=0 -f spec/db/test_safeguards.sql
-- ผลที่ถูกต้อง: ทุกกรณีต้องขึ้น PASS
-- =============================================================================

\set QUIET on
\pset pager off
SET client_min_messages TO WARNING;

CREATE TEMP TABLE test_result (
    test_id     TEXT,
    description TEXT,
    expectation TEXT,
    outcome     TEXT
);

-- ฟังก์ชันช่วย: รัน SQL ที่ควรล้มเหลว แล้วบันทึกว่าล้มเหลวจริงหรือไม่
CREATE OR REPLACE FUNCTION pg_temp.expect_rejection(
    p_test_id TEXT, p_desc TEXT, p_sql TEXT
) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        INSERT INTO test_result VALUES (p_test_id, p_desc, 'ต้องถูกปฏิเสธ', 'FAIL — ระบบยอมรับ');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO test_result VALUES (p_test_id, p_desc, 'ต้องถูกปฏิเสธ', 'PASS — ถูกปฏิเสธ: ' || left(SQLERRM, 60));
    END;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.expect_success(
    p_test_id TEXT, p_desc TEXT, p_sql TEXT
) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        INSERT INTO test_result VALUES (p_test_id, p_desc, 'ต้องสำเร็จ', 'PASS — สำเร็จ');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO test_result VALUES (p_test_id, p_desc, 'ต้องสำเร็จ', 'FAIL — ' || left(SQLERRM, 60));
    END;
END;
$$;

-- ---------------------------------------------------------------------------
-- ข้อมูลตั้งต้นสำหรับการทดสอบ
-- ---------------------------------------------------------------------------
INSERT INTO core.foreign_national (fn_id, person_category, nationality_code, retention_until)
VALUES ('FN-000000000001', 'G2', 'MMR', DATE '2040-01-01');

INSERT INTO core.foreign_national
    (fn_id, person_category, nationality_code, protected_status, protected_reason_code, protected_since, retention_until)
VALUES ('FN-000000000002', 'G8', 'MMR', TRUE, 'TIP_VICTIM', now(), DATE '2040-01-01');

INSERT INTO governance.consent_record (consent_id, fn_id, purpose_code, consent_text_version, language_code, retention_until)
VALUES ('11111111-1111-1111-1111-111111111111', 'FN-000000000001', 'SELF_SERVICE', 'v1', 'my', DATE '2040-01-01');

-- ---------------------------------------------------------------------------
-- PG-2 : ตั้งการติดตามระดับ L3 โดยไม่มีเลขที่คำสั่ง ต้องทำไม่ได้
--        (docs/07-modules.md FR-M07-05, FR-M07-08)
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_rejection('PG-2a',
  'ตั้ง L3 โดยไม่มี order_ref',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, expires_at, approved_by, issuing_authority)
       VALUES ('FN-000000000001','L3','LOC_ORDER_L3', now() + interval '30 days', 'officer-01', 'ศาลอาญา')$sql$);

SELECT pg_temp.expect_rejection('PG-2b',
  'ตั้ง L3 โดยไม่มีวันหมดอายุ',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, order_ref, issuing_authority, approved_by)
       VALUES ('FN-000000000001','L3','LOC_ORDER_L3','คดีดำ 123/2570','ศาลอาญา','officer-01')$sql$);

SELECT pg_temp.expect_rejection('PG-2c',
  'ตั้ง L3 โดยไม่มีหน่วยงานผู้ออกคำสั่ง',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, order_ref, expires_at, approved_by)
       VALUES ('FN-000000000001','L3','LOC_ORDER_L3','คดีดำ 123/2570', now() + interval '30 days','officer-01')$sql$);

SELECT pg_temp.expect_success('PG-2d',
  'ตั้ง L3 เมื่อมีเลขที่คำสั่ง หน่วยงาน ผู้อนุมัติ และวันหมดอายุครบถ้วน',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, order_ref, issuing_authority, approved_by, expires_at)
       VALUES ('FN-000000000001','L3','LOC_ORDER_L3','คดีดำ 123/2570','ศาลอาญา','officer-01', now() + interval '30 days')$sql$);

SELECT pg_temp.expect_rejection('PG-2e',
  'ตั้ง L2 โดยไม่มีความยินยอม',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, approved_by, expires_at)
       VALUES ('FN-000000000001','L2','LOC_CONSENT_L2','officer-01', now() + interval '90 days')$sql$);

SELECT pg_temp.expect_success('PG-2f',
  'ตั้ง L2 เมื่อมีความยินยอมและวันหมดอายุ',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, consent_id, approved_by, expires_at)
       VALUES ('FN-000000000001','L2','LOC_CONSENT_L2','11111111-1111-1111-1111-111111111111','officer-01', now() + interval '90 days')$sql$);

SELECT pg_temp.expect_rejection('PG-2g',
  'ตั้ง L0/L1 พร้อมเลขที่คำสั่ง (ป้องกันการขยายขอบเขตโดยพฤตินัย)',
  $sql$INSERT INTO core.location_assurance (fn_id, level, legal_basis_code, order_ref)
       VALUES ('FN-000000000001','L1','WORK_PERMIT','คดีดำ 999/2570')$sql$);

-- ---------------------------------------------------------------------------
-- PG-9 : บันทึกคะแนนความเสี่ยงโดยไม่มีคำอธิบาย ต้องทำไม่ได้
--        (docs/07-modules.md FR-M09-02)
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_rejection('PG-9a',
  'บันทึกคะแนนความเสี่ยงโดยไม่มี explanation',
  $sql$INSERT INTO core.risk_assessment (fn_id, dimension, score, band, model_id, model_version, expires_at, retention_until)
       VALUES ('FN-000000000001','OVERSTAY_RISK',0.61,'MEDIUM','AI-02','1.0', now() + interval '30 days', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('PG-9b',
  'บันทึกคะแนนความเสี่ยงโดยมี explanation ที่ไม่มีปัจจัยใดเลย',
  $sql$INSERT INTO core.risk_assessment (fn_id, dimension, score, band, explanation, model_id, model_version, expires_at, retention_until)
       VALUES ('FN-000000000001','OVERSTAY_RISK',0.61,'MEDIUM','{"factors":[]}'::jsonb,'AI-02','1.0', now() + interval '30 days', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_success('PG-9c',
  'บันทึกคะแนนความเสี่ยงพร้อมคำอธิบายที่มีปัจจัยจริง',
  $sql$INSERT INTO core.risk_assessment (fn_id, dimension, score, band, explanation, model_id, model_version, expires_at, retention_until)
       VALUES ('FN-000000000001','OVERSTAY_RISK',0.61,'MEDIUM',
               '{"factors":[{"label":"เคยแจ้งล่าช้า 2 ครั้ง","contribution":0.28},{"label":"มีเบอร์ติดต่อได้","contribution":-0.09}],"method":"SHAP"}'::jsonb,
               'AI-02','1.0', now() + interval '30 days', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('PG-9d',
  'ประเมินความเสี่ยงโดยไม่ระบุว่าเป็นของบุคคลหรือนิติบุคคล',
  $sql$INSERT INTO core.risk_assessment (dimension, score, band, explanation, model_id, model_version, expires_at, retention_until)
       VALUES ('OVERSTAY_RISK',0.5,'LOW','{"factors":[{"label":"x","contribution":0.1}]}'::jsonb,'AI-02','1.0', now() + interval '30 days', DATE '2040-01-01')$sql$);

-- ---------------------------------------------------------------------------
-- PG-10 : บันทึกการเข้าถึงข้อมูลต้องแก้ไขหรือลบไม่ได้
--         (docs/12-security-privacy.md §12.3 IC-3)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS governance.access_log_2570_01
    PARTITION OF governance.access_log
    FOR VALUES FROM ('2570-01-01') TO ('2570-02-01');
CREATE TABLE IF NOT EXISTS governance.access_log_default
    PARTITION OF governance.access_log DEFAULT;

INSERT INTO governance.access_log
    (actor_id, actor_role, actor_agency, subject_fn_id, purpose_code, fields_accessed, operation, result, hash_self)
VALUES ('officer-01','U5','IMMIGRATION','FN-000000000001','FIELD_INSPECTION',
        ARRAY['stay_status'],'READ','ALLOWED', digest('seed','sha256'));

SELECT pg_temp.expect_rejection('PG-10a',
  'แก้ไขบันทึกการเข้าถึงข้อมูล',
  $sql$UPDATE governance.access_log SET purpose_code = 'SELF_SERVICE' WHERE actor_id = 'officer-01'$sql$);

SELECT pg_temp.expect_rejection('PG-10b',
  'ลบบันทึกการเข้าถึงข้อมูล',
  $sql$DELETE FROM governance.access_log WHERE actor_id = 'officer-01'$sql$);

SELECT pg_temp.expect_rejection('PG-10c',
  'บันทึกการเข้าถึงโดยไม่ระบุ purpose code',
  $sql$INSERT INTO governance.access_log
       (actor_id, actor_role, actor_agency, subject_fn_id, fields_accessed, operation, result, hash_self)
       VALUES ('officer-02','U5','IMMIGRATION','FN-000000000001',ARRAY['stay_status'],'READ','ALLOWED', digest('x','sha256'))$sql$);

-- ---------------------------------------------------------------------------
-- ข้อบังคับอื่นที่สำคัญ
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_rejection('SG-1',
  'ติดธงคุ้มครองพิเศษโดยไม่ระบุเหตุผล',
  $sql$INSERT INTO core.foreign_national (fn_id, person_category, protected_status, retention_until)
       VALUES ('FN-000000000003','G8', TRUE, DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('SG-2',
  'สร้าง FN-ID ที่ผิดรูปแบบ',
  $sql$INSERT INTO core.foreign_national (fn_id, person_category, retention_until)
       VALUES ('BADFORMAT-0001','G2', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('SG-3',
  'ยกเลิกการเชื่อมโยงอัตลักษณ์โดยไม่ระบุเหตุผล',
  $sql$INSERT INTO core.identity_link (fn_id, external_system, external_id_hash, confidence, match_method, match_features, status)
       VALUES ('FN-000000000001','SSO', digest('a','sha256'), 0.99,'DETERMINISTIC','{}'::jsonb,'REVOKED')$sql$);

SELECT pg_temp.expect_rejection('SG-4',
  'ผูกอัตลักษณ์ด้วยคนโดยไม่มีผู้ตรวจสอบ',
  $sql$INSERT INTO core.identity_link (fn_id, external_system, external_id_hash, confidence, match_method, match_features)
       VALUES ('FN-000000000001','DOPA', digest('b','sha256'), 0.80,'MANUAL','{}'::jsonb)$sql$);

-- สร้างพาร์ทิชันก่อน เพื่อให้ SG-5 ถูกปฏิเสธด้วย CHECK constraint จริง ไม่ใช่เพราะไม่มีพาร์ทิชัน
CREATE TABLE IF NOT EXISTS core.movement_event_default
    PARTITION OF core.movement_event DEFAULT;

SELECT pg_temp.expect_success('SG-5a',
  'บันทึกการปฏิเสธการเข้าเมืองพร้อมเหตุผลและผู้ตัดสิน',
  $sql$INSERT INTO core.movement_event (fn_id, event_type, occurred_at, refusal_reason_code, deciding_officer, source_system, retention_until)
       VALUES ('FN-000000000001','ENTRY_REFUSED', TIMESTAMPTZ '2570-01-15 08:00+07','IMM_S12_3','officer-07','IMMIGRATION', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('SG-5b',
  'บันทึกการปฏิเสธการเข้าเมืองโดยไม่ระบุเหตุผลและผู้ตัดสิน',
  $sql$INSERT INTO core.movement_event (fn_id, event_type, occurred_at, source_system, retention_until)
       VALUES ('FN-000000000001','ENTRY_REFUSED', TIMESTAMPTZ '2570-01-15 08:00+07','IMMIGRATION', DATE '2040-01-01')$sql$);

SELECT pg_temp.expect_rejection('SG-6',
  'บันทึกจุดพิกัดโดยไม่กำหนดวันลบ',
  $sql$INSERT INTO core.location_point (assurance_id, geo_point_enc, purge_after)
       SELECT assurance_id, digest('geo','sha256'), NULL FROM core.location_assurance LIMIT 1$sql$);

SELECT pg_temp.expect_rejection('SG-7',
  'ปฏิเสธคำขอใช้สิทธิของเจ้าของข้อมูลโดยไม่ระบุเหตุผล',
  $sql$INSERT INTO governance.data_subject_request (fn_id, request_type, due_at, status)
       VALUES ('FN-000000000001','ERASURE', now() + interval '30 days','REJECTED')$sql$);

SELECT pg_temp.expect_rejection('SG-8',
  'ใช้โควตาการจ้างงานเกินที่ได้รับอนุมัติ',
  $sql$INSERT INTO core.employer (juristic_id, name_th, quota_total, quota_used)
       VALUES ('0105500000001','บริษัททดสอบ จำกัด', 10, 11)$sql$);

-- ---------------------------------------------------------------------------
-- รายงานผล
-- ---------------------------------------------------------------------------
\set QUIET off
\echo ''
\echo '==============================================================================='
\echo '  ผลการทดสอบข้อบังคับทางกฎหมายที่ระดับฐานข้อมูล (FNMS)'
\echo '==============================================================================='

SELECT test_id AS "รหัส", description AS "กรณีทดสอบ", outcome AS "ผล" FROM test_result ORDER BY test_id;

\echo ''
SELECT
    count(*)                                                AS "ทดสอบทั้งหมด",
    count(*) FILTER (WHERE outcome LIKE 'PASS%')            AS "ผ่าน",
    count(*) FILTER (WHERE outcome LIKE 'FAIL%')            AS "ไม่ผ่าน"
FROM test_result;

-- ทำให้ exit code ไม่เป็นศูนย์เมื่อมีกรณีที่ไม่ผ่าน (ใช้กับ ON_ERROR_STOP=1 ใน CI)
DO $check$
DECLARE
    n_failed INTEGER;
BEGIN
    SELECT count(*) INTO n_failed FROM test_result WHERE outcome LIKE 'FAIL%';
    IF n_failed > 0 THEN
        RAISE EXCEPTION 'การทดสอบข้อบังคับไม่ผ่าน % กรณี — ห้ามตรวจรับระบบ (docs/20-acceptance.md AC-4)', n_failed;
    END IF;
    RAISE NOTICE 'ผ่านทุกกรณี — ข้อบังคับทางกฎหมายบังคับใช้ได้จริงที่ระดับฐานข้อมูล';
END;
$check$;
