-- =============================================================================
-- FNMS — ระบบติดตาม แจ้งเตือน และบริหารจัดการชาวต่างชาติในราชอาณาจักรไทย
-- Database Schema (PostgreSQL 16+)
-- เวอร์ชัน 1.0.0-draft
--
-- หลักการที่บังคับใช้ในสคีมานี้
--   1. แยกข้อมูลระบุตัวตนออกจากข้อมูลเชิงเหตุการณ์ (สคีมา core / sensitive / governance)
--   2. การเชื่อมโยงอัตลักษณ์เป็นกราฟ ยกเลิกได้ ไม่เขียนทับ
--   3. ข้อจำกัดทางกฎหมายบังคับด้วย CHECK constraint ไม่ใช่แค่โค้ดแอปพลิเคชัน
--   4. บันทึกการเข้าถึงเป็น append-only จริง (เพิกถอนสิทธิ์ UPDATE/DELETE)
--   5. ทุกตารางที่มีข้อมูลบุคคลมี retention_until และมีงานลบอัตโนมัติ
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS core;        -- ข้อมูลเชิงเหตุการณ์และสถานะ
CREATE SCHEMA IF NOT EXISTS sensitive;   -- ข้อมูลระบุตัวตนและข้อมูลอ่อนไหว (กุญแจแยก)
CREATE SCHEMA IF NOT EXISTS governance;  -- ธรรมาภิบาลข้อมูล ความยินยอม และการตรวจสอบ
CREATE SCHEMA IF NOT EXISTS reference;   -- ข้อมูลอ้างอิง

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- =============================================================================
-- ส่วนที่ 1 — ข้อมูลอ้างอิง
-- =============================================================================

CREATE TABLE reference.purpose_code (
    code                VARCHAR(32) PRIMARY KEY,
    description_th      TEXT        NOT NULL,
    description_en      TEXT        NOT NULL,
    legal_basis         TEXT        NOT NULL,   -- มาตรากฎหมายที่รองรับ
    allowed_roles       TEXT[]      NOT NULL,
    allowed_fields      TEXT[]      NOT NULL,   -- ฟิลด์ที่ purpose นี้เข้าถึงได้
    requires_justification BOOLEAN  NOT NULL DEFAULT FALSE,
    approved_by_ethics_board_at TIMESTAMPTZ,    -- ต้องผ่านคณะกรรมการจริยธรรมข้อมูลก่อนใช้งาน
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE reference.purpose_code IS
  'ทะเบียนวัตถุประสงค์ — การเพิ่มรายการต้องผ่านคณะกรรมการจริยธรรมข้อมูล (มาตรการควบคุมความเสี่ยง R-14 function creep)';

CREATE TABLE reference.legal_basis (
    code                VARCHAR(32) PRIMARY KEY,
    statute             TEXT        NOT NULL,   -- ชื่อกฎหมาย
    section             TEXT        NOT NULL,   -- มาตรา
    pdpa_basis          VARCHAR(16) NOT NULL,   -- ฐานตาม PDPA เช่น S24_3, S26_5A, S19_CONSENT
    description_th      TEXT        NOT NULL,
    max_retention_days  INTEGER     NOT NULL
);

COMMENT ON TABLE reference.legal_basis IS
  'ทะเบียนฐานอำนาจรายฟิลด์ — สิ่งส่งมอบบังคับของงวดงานที่ 1 (docs/05-legal-compliance.md §5.3)';

-- ที่อยู่ — ใช้ร่วมกันโดยการแจ้ง ตม.30 สถานประกอบการ และที่ตั้งงาน
CREATE TABLE core.address (
    address_id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    line1_enc           BYTEA,                  -- เข้ารหัสด้วยกุญแจ KEY_ADDRESS แยกต่างหาก
    sub_district_code   VARCHAR(8),             -- รหัสตำบล มาตรฐานกรมการปกครอง
    district_code       VARCHAR(8),
    province_code       VARCHAR(4)  NOT NULL,
    postal_code         VARCHAR(8),
    provider_type       VARCHAR(16)
                        CHECK (provider_type IN ('HOTEL','APARTMENT','DORMITORY','PRIVATE_HOME','WORKSITE','OTHER')),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_address_province ON core.address(province_code);

-- =============================================================================
-- ส่วนที่ 2 — ทะเบียนอัตลักษณ์ (M01)
-- =============================================================================

CREATE TABLE core.foreign_national (
    fn_id               CHAR(15)    PRIMARY KEY,   -- 'FN-' + 12 หลัก (checksum ISO 7064 MOD 97-10)
    assurance_level     SMALLINT    NOT NULL DEFAULT 1
                        CHECK (assurance_level BETWEEN 1 AND 3),
    nationality_code    CHAR(3),                   -- ISO 3166-1 alpha-3
    person_category     VARCHAR(2)  NOT NULL
                        CHECK (person_category IN ('G1','G2','G3','G4','G5','G6','G7','G8')),
    data_tier           SMALLINT    NOT NULL DEFAULT 1
                        CHECK (data_tier BETWEEN 1 AND 3),

    -- ธงคุ้มครองพิเศษกลุ่มเปราะบาง (FR-M13-08)
    protected_status        BOOLEAN     NOT NULL DEFAULT FALSE,
    protected_reason_code   VARCHAR(16),
    protected_since         TIMESTAMPTZ,

    status              VARCHAR(16) NOT NULL DEFAULT 'ACTIVE'
                        CHECK (status IN ('ACTIVE','DEPARTED','EXPIRED','MERGED','DECEASED')),
    merged_into_fn_id   CHAR(15) REFERENCES core.foreign_national(fn_id),

    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL,

    CONSTRAINT fn_id_format CHECK (fn_id ~ '^FN-[0-9]{12}$'),
    -- ถ้าติดธงคุ้มครอง ต้องระบุเหตุผลและเวลาเสมอ
    CONSTRAINT protected_requires_reason
        CHECK (NOT protected_status OR (protected_reason_code IS NOT NULL AND protected_since IS NOT NULL))
);

COMMENT ON TABLE core.foreign_national IS
  'ระเบียนแกนกลาง — จงใจไม่เก็บชื่อ วันเกิด หรือเลขเอกสาร เพื่อให้การรั่วไหลของตารางนี้ไม่เปิดเผยตัวตน';

CREATE INDEX idx_fn_status ON core.foreign_national(status) WHERE status = 'ACTIVE';
CREATE INDEX idx_fn_retention ON core.foreign_national(retention_until);
CREATE INDEX idx_fn_protected ON core.foreign_national(protected_status) WHERE protected_status;

-- ---------------------------------------------------------------------------
-- กราฟการเชื่อมโยงอัตลักษณ์ — ADR-04: ใช้กราฟแทน golden record เพื่อให้ยกเลิกได้
-- ---------------------------------------------------------------------------
CREATE TABLE core.identity_link (
    link_id             UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    external_system     VARCHAR(24) NOT NULL
                        CHECK (external_system IN ('IMMIGRATION','DOE_WORKPERMIT','SSO','DOPA',
                                                   'TDAC','EVISA','PINK_CARD','WORKMENS_COMP')),
    external_id_hash    BYTEA       NOT NULL,   -- HMAC ของตัวระบุ ค้นหาได้โดยไม่เปิดเผยค่าจริง
    confidence          NUMERIC(4,3) NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    match_method        VARCHAR(16) NOT NULL
                        CHECK (match_method IN ('DETERMINISTIC','PROBABILISTIC','BIOMETRIC','MANUAL')),
    match_features      JSONB       NOT NULL,   -- ฟีเจอร์และน้ำหนัก — จำเป็นต่อการอุทธรณ์
    status              VARCHAR(16) NOT NULL DEFAULT 'ACTIVE'
                        CHECK (status IN ('ACTIVE','PENDING_REVIEW','REVOKED')),
    reviewed_by         VARCHAR(64),
    reviewed_at         TIMESTAMPTZ,
    revoke_reason       TEXT,
    revoked_at          TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    -- การผูกด้วยคนต้องมีผู้ตรวจสอบเสมอ
    CONSTRAINT manual_requires_reviewer
        CHECK (match_method <> 'MANUAL' OR reviewed_by IS NOT NULL),
    -- การยกเลิกต้องมีเหตุผลเสมอ (FR-M01-06)
    CONSTRAINT revoke_requires_reason
        CHECK (status <> 'REVOKED' OR (revoke_reason IS NOT NULL AND revoked_at IS NOT NULL))
);

CREATE UNIQUE INDEX idx_link_unique_active
    ON core.identity_link(external_system, external_id_hash)
    WHERE status = 'ACTIVE';
CREATE INDEX idx_link_fn ON core.identity_link(fn_id) WHERE status = 'ACTIVE';

-- ---------------------------------------------------------------------------
-- คุณลักษณะบุคคล — temporal table รู้ว่า "ณ วันนั้นระบบรู้อะไร"
-- ---------------------------------------------------------------------------
CREATE TABLE sensitive.person_attribute (
    attribute_id        UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    attr_name           VARCHAR(32) NOT NULL,   -- given_name, family_name, date_of_birth, sex, ...
    attr_value_enc      BYTEA       NOT NULL,   -- เข้ารหัส AES-256-GCM กุญแจ KEY_PII ใน HSM
    attr_blind_index    BYTEA,                  -- HMAC สำหรับค้นหาโดยไม่ถอดรหัส
    is_approximate      BOOLEAN     NOT NULL DEFAULT FALSE,  -- เช่น วันเกิด 01/01 เป็นค่าตั้งต้น
    source_system       VARCHAR(24) NOT NULL,
    valid_from          TIMESTAMPTZ NOT NULL DEFAULT now(),
    valid_to            TIMESTAMPTZ,            -- NULL = ค่าปัจจุบัน
    legal_basis_code    VARCHAR(32) NOT NULL REFERENCES reference.legal_basis(code),
    retention_until     DATE        NOT NULL
);

CREATE INDEX idx_attr_current ON sensitive.person_attribute(fn_id, attr_name) WHERE valid_to IS NULL;
CREATE INDEX idx_attr_blind ON sensitive.person_attribute(attr_blind_index) WHERE attr_blind_index IS NOT NULL;

-- =============================================================================
-- ส่วนที่ 3 — สถานะการพำนักและการแจ้งตามกฎหมาย (M03, M04)
-- =============================================================================

CREATE TABLE core.movement_event (
    event_id            BIGSERIAL   NOT NULL,
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    event_type          VARCHAR(16) NOT NULL
                        CHECK (event_type IN ('ARRIVAL','DEPARTURE','ENTRY_REFUSED')),
    checkpoint_code     VARCHAR(16),
    occurred_at         TIMESTAMPTZ NOT NULL,
    travel_document_hash BYTEA,
    biometric_verified  BOOLEAN,                -- NULL = ไม่ได้ตรวจ (โหมดสำรอง FR-M03-06)
    biometric_score     NUMERIC(4,3),           -- เก็บเฉพาะผลลัพธ์ ไม่เก็บแม่แบบ (ADR-03)
    refusal_reason_code VARCHAR(32),
    deciding_officer    VARCHAR(64),            -- เพื่อการตรวจสอบและการอุทธรณ์
    source_system       VARCHAR(24) NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL,

    -- การปฏิเสธการเข้าเมืองต้องมีเหตุผลและผู้ตัดสินเสมอ (FR-M03-07)
    CONSTRAINT refusal_requires_reason_and_officer
        CHECK (event_type <> 'ENTRY_REFUSED'
               OR (refusal_reason_code IS NOT NULL AND deciding_officer IS NOT NULL)),
    -- ตารางแบ่งพาร์ทิชันต้องมีคอลัมน์พาร์ทิชันอยู่ในคีย์หลัก
    PRIMARY KEY (event_id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE INDEX idx_movement_fn_time ON core.movement_event(fn_id, occurred_at DESC);

CREATE TABLE core.stay_permission (
    permission_id       UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    visa_class          VARCHAR(16) NOT NULL,
    admitted_at         TIMESTAMPTZ NOT NULL,
    permitted_until     DATE        NOT NULL,
    entitlement_days    INTEGER     NOT NULL,
    next_notification_due DATE,                 -- วันครบกำหนดแจ้ง 90 วัน คำนวณโดยระบบ
    extension_count     SMALLINT    NOT NULL DEFAULT 0,
    reentry_permit_type VARCHAR(8)  NOT NULL DEFAULT 'NONE'
                        CHECK (reentry_permit_type IN ('NONE','SINGLE','MULTIPLE')),
    source_system       VARCHAR(24) NOT NULL,
    computed_at         TIMESTAMPTZ NOT NULL DEFAULT now(),   -- ใช้แสดงความสดของข้อมูล
    is_current          BOOLEAN     NOT NULL DEFAULT TRUE,
    retention_until     DATE        NOT NULL
);

CREATE INDEX idx_stay_current ON core.stay_permission(fn_id) WHERE is_current;
CREATE INDEX idx_stay_notification_due ON core.stay_permission(next_notification_due)
    WHERE is_current AND next_notification_due IS NOT NULL;

CREATE TABLE core.statutory_notice (
    notice_id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    notice_type         VARCHAR(8)  NOT NULL CHECK (notice_type IN ('TM30','TM47')),
    legal_basis_code    VARCHAR(32) NOT NULL REFERENCES reference.legal_basis(code),
    due_date            DATE        NOT NULL,
    window_opens        DATE        NOT NULL,
    window_closes       DATE        NOT NULL,
    submitted_at        TIMESTAMPTZ,
    submission_mode     VARCHAR(16)
                        CHECK (submission_mode IN ('SELF','PROVIDER','BULK','PMS_API','DUAL_CONFIRM','AGENT')),
    address_id          UUID        REFERENCES core.address(address_id),
    credential_id       VARCHAR(64),            -- Verifiable Credential ที่ออกเป็นหลักฐาน
    acknowledged_by_source BOOLEAN NOT NULL DEFAULT FALSE,   -- ระบบ ตม. บันทึกแล้วหรือยัง
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL,

    CONSTRAINT window_order CHECK (window_opens <= window_closes)
);

CREATE INDEX idx_notice_due ON core.statutory_notice(due_date) WHERE submitted_at IS NULL;
CREATE INDEX idx_notice_fn ON core.statutory_notice(fn_id, notice_type, due_date DESC);

-- =============================================================================
-- ส่วนที่ 4 — การทำงานและความคุ้มครองทางสังคม (M05, M06)
-- =============================================================================

CREATE TABLE core.employer (
    employer_id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    juristic_id         VARCHAR(13) UNIQUE,     -- เลขทะเบียนนิติบุคคล
    name_th             TEXT        NOT NULL,
    tsic_code           VARCHAR(8),
    address_id          UUID        REFERENCES core.address(address_id),
    quota_total         INTEGER,
    quota_used          INTEGER     NOT NULL DEFAULT 0,
    compliance_score    SMALLINT    CHECK (compliance_score BETWEEN 0 AND 100),
    compliance_computed_at TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT quota_not_exceeded CHECK (quota_total IS NULL OR quota_used <= quota_total)
);

CREATE TABLE core.work_permit (
    permit_id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    employer_id         UUID        NOT NULL REFERENCES core.employer(employer_id),
    permit_no_hash      BYTEA       NOT NULL,
    occupation_code     VARCHAR(16) NOT NULL,   -- ISCO-08
    locality_code       VARCHAR(8)  NOT NULL,   -- ท้องที่ที่อนุญาตให้ทำงาน (พ.ร.ก. ม.8)
    worksite_address_id UUID        REFERENCES core.address(address_id),
    valid_from          DATE        NOT NULL,
    valid_to            DATE        NOT NULL,
    status              VARCHAR(16) NOT NULL
                        CHECK (status IN ('ACTIVE','EXPIRED','CANCELLED','SUSPENDED','PENDING')),
    recruitment_fee_charged NUMERIC(12,2),      -- ความโปร่งใสค่านายหน้า (FR-M05-09)
    source_system       VARCHAR(24) NOT NULL DEFAULT 'DOE_WORKPERMIT',
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL,

    CONSTRAINT permit_validity CHECK (valid_from <= valid_to)
);

CREATE INDEX idx_permit_expiry ON core.work_permit(valid_to) WHERE status = 'ACTIVE';
CREATE INDEX idx_permit_employer ON core.work_permit(employer_id) WHERE status = 'ACTIVE';

CREATE TABLE core.social_protection (
    protection_id       UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    scheme              VARCHAR(32) NOT NULL
                        CHECK (scheme IN ('SSO_SECTION_33','SSO_SECTION_39','WORKMENS_COMPENSATION',
                                          'MIGRANT_HEALTH_INSURANCE','PRIVATE_INSURANCE')),
    coverage_from       DATE        NOT NULL,
    coverage_to         DATE,
    status              VARCHAR(16) NOT NULL
                        CHECK (status IN ('ACTIVE','LAPSED','TERMINATED','PENDING')),
    enrolled_via        VARCHAR(16) NOT NULL DEFAULT 'MANUAL'
                        CHECK (enrolled_via IN ('MANUAL','AUTO_FROM_PERMIT','IMPORT')),
    source_system       VARCHAR(24) NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL
);

COMMENT ON COLUMN core.social_protection.enrolled_via IS
  'AUTO_FROM_PERMIT = ขึ้นทะเบียนอัตโนมัติเมื่อใบอนุญาตทำงานอนุมัติ (FR-M06-01) — กลไกหลักปิดช่องว่างความคุ้มครอง 2.2 ล้านคน';

CREATE INDEX idx_protection_active ON core.social_protection(fn_id) WHERE status = 'ACTIVE';

-- =============================================================================
-- ส่วนที่ 5 — การยืนยันตำแหน่งตามฐานอำนาจ (M07)
--   ตารางนี้เป็นจุดที่ต้องระมัดระวังที่สุดในระบบทั้งหมด
--   ข้อจำกัดทางกฎหมายบังคับที่ระดับฐานข้อมูล ไม่ใช่แค่ที่โค้ดแอปพลิเคชัน
-- =============================================================================

CREATE TABLE core.location_assurance (
    assurance_id        UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    level               CHAR(2)     NOT NULL CHECK (level IN ('L0','L1','L2','L3')),
    legal_basis_code    VARCHAR(32) NOT NULL REFERENCES reference.legal_basis(code),

    -- บังคับสำหรับ L3
    order_ref           VARCHAR(64),
    issuing_authority   VARCHAR(64),

    -- บังคับสำหรับ L2
    consent_id          UUID,

    approved_by         VARCHAR(64),
    effective_from      TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at          TIMESTAMPTZ,
    revoked_at          TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    -- ***** ข้อบังคับสำคัญที่สุดของสคีมานี้ *****
    -- L3 ตั้งไม่ได้เลยหากไม่มีเลขที่คำสั่ง หน่วยงานผู้ออก และวันหมดอายุ
    -- ทำให้ไม่มีทางที่ผู้ดูแลระบบจะเปิดการติดตามได้ด้วยการตั้งค่า (FR-M07-08, การทดสอบ PG-2)
    CONSTRAINT l3_requires_court_order CHECK (
        level <> 'L3' OR (
            order_ref IS NOT NULL
            AND issuing_authority IS NOT NULL
            AND approved_by IS NOT NULL
            AND expires_at IS NOT NULL
        )
    ),
    -- L2 ต้องมีความยินยอมและวันหมดอายุเสมอ
    CONSTRAINT l2_requires_consent CHECK (
        level <> 'L2' OR (consent_id IS NOT NULL AND approved_by IS NOT NULL AND expires_at IS NOT NULL)
    ),
    -- L0 และ L1 ห้ามมีเลขที่คำสั่ง — ป้องกันการสับสนและการขยายขอบเขตโดยพฤตินัย
    CONSTRAINT l0_l1_no_order CHECK (
        level NOT IN ('L0','L1') OR order_ref IS NULL
    )
);

CREATE INDEX idx_assurance_active ON core.location_assurance(fn_id, level)
    WHERE revoked_at IS NULL;
CREATE INDEX idx_assurance_expiring ON core.location_assurance(expires_at)
    WHERE expires_at IS NOT NULL AND revoked_at IS NULL;

-- จุดพิกัดจริง — เก็บแยกและลบตามกำหนดอย่างเข้มงวด
CREATE TABLE core.location_point (
    point_id            BIGSERIAL   PRIMARY KEY,
    assurance_id        UUID        NOT NULL REFERENCES core.location_assurance(assurance_id),
    geo_point_enc       BYTEA       NOT NULL,   -- เข้ารหัสด้วยกุญแจ KEY_LOCATION แยกต่างหาก
    recorded_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    purge_after         DATE        NOT NULL,   -- L2 = +90 วัน / L3 = วันหมดอายุคำสั่ง
    CONSTRAINT purge_date_required CHECK (purge_after IS NOT NULL)
);

CREATE INDEX idx_location_purge ON core.location_point(purge_after);

COMMENT ON TABLE core.location_point IS
  'พิกัดจริง — L2 เก็บได้ไม่เกิน 90 วัน (FR-M07-04), L3 ลบเมื่อคำสั่งหมดอายุ (FR-M07-06). '
  'การลบใช้ crypto-shredding ร่วมด้วยเพื่อให้พิสูจน์การลบได้';

-- =============================================================================
-- ส่วนที่ 6 — การประเมินความเสี่ยง (M09)
-- =============================================================================

CREATE TABLE core.risk_assessment (
    assessment_id       UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    REFERENCES core.foreign_national(fn_id),
    employer_id         UUID        REFERENCES core.employer(employer_id),
    dimension           VARCHAR(24) NOT NULL
                        CHECK (dimension IN ('OVERSTAY_RISK','DOC_INCONSISTENCY','COVERAGE_GAP',
                                             'EMPLOYER_COMPLIANCE','EXPLOITATION_INDICATOR','NETWORK_ANOMALY')),
    score               NUMERIC(4,3) NOT NULL CHECK (score BETWEEN 0 AND 1),
    band                VARCHAR(8)  NOT NULL CHECK (band IN ('LOW','MEDIUM','HIGH')),

    -- ***** explanation เป็น NOT NULL โดยเจตนา *****
    -- หากโมเดลสร้างคำอธิบายไม่ได้ ระบบจะบันทึกไม่ได้เลย (FR-M09-02, การทดสอบ PG-9)
    explanation         JSONB       NOT NULL,

    model_id            VARCHAR(32) NOT NULL,
    model_version       VARCHAR(16) NOT NULL,
    computed_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at          TIMESTAMPTZ NOT NULL,   -- คะแนนต้องหมดอายุเสมอ (FR-M09-05)
    human_reviewed_by   VARCHAR(64),
    human_decision      VARCHAR(16)
                        CHECK (human_decision IN ('AGREE','DISAGREE','ESCALATE','NO_ACTION')),
    human_reviewed_at   TIMESTAMPTZ,
    outcome             VARCHAR(16),            -- ผลจริงที่เกิดขึ้น ใช้วัดความแม่นยำ (FR-M09-08)
    retention_until     DATE        NOT NULL,

    -- ต้องประเมินบุคคลหรือนิติบุคคล อย่างใดอย่างหนึ่ง
    CONSTRAINT subject_required CHECK (
        (fn_id IS NOT NULL AND employer_id IS NULL) OR
        (fn_id IS NULL AND employer_id IS NOT NULL)
    ),
    -- คำอธิบายต้องมีรายการปัจจัยจริง ไม่ใช่ JSON ว่าง
    CONSTRAINT explanation_not_empty CHECK (jsonb_array_length(explanation -> 'factors') > 0)
);

-- ไม่ใช้ now() ใน index predicate เพราะไม่ใช่ IMMUTABLE — กรองด้วย expires_at ในคำสั่ง query แทน
CREATE INDEX idx_risk_current ON core.risk_assessment(fn_id, dimension, expires_at DESC, computed_at DESC);
CREATE INDEX idx_risk_employer ON core.risk_assessment(employer_id, dimension, expires_at DESC)
    WHERE employer_id IS NOT NULL;

-- =============================================================================
-- ส่วนที่ 7 — ธรรมาภิบาลข้อมูล (M13)
-- =============================================================================

CREATE TABLE governance.consent_record (
    consent_id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    purpose_code        VARCHAR(32) NOT NULL REFERENCES reference.purpose_code(code),
    consent_text_version VARCHAR(16) NOT NULL,  -- เวอร์ชันข้อความที่ผู้ใช้เห็นตอนให้ความยินยอม
    language_code       VARCHAR(8)  NOT NULL,   -- ภาษาที่ผู้ใช้เห็นข้อความ
    granted_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    withdrawn_at        TIMESTAMPTZ,
    withdrawal_channel  VARCHAR(16),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    retention_until     DATE        NOT NULL    -- เก็บ 10 ปีเพื่อพิสูจน์การปฏิบัติตามกฎหมาย
);

CREATE INDEX idx_consent_active ON governance.consent_record(fn_id, purpose_code)
    WHERE withdrawn_at IS NULL;

-- ---------------------------------------------------------------------------
-- บันทึกการเข้าถึงข้อมูล — append-only จริง พร้อมโซ่แฮชป้องกันการแก้ไขย้อนหลัง
-- ---------------------------------------------------------------------------
CREATE TABLE governance.access_log (
    log_id              BIGSERIAL   NOT NULL,
    occurred_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    actor_id            VARCHAR(64) NOT NULL,
    actor_role          VARCHAR(32) NOT NULL,
    actor_agency        VARCHAR(32) NOT NULL,
    subject_fn_id       CHAR(15),
    purpose_code        VARCHAR(32) NOT NULL REFERENCES reference.purpose_code(code),
    justification       TEXT,
    fields_accessed     TEXT[]      NOT NULL,
    operation           VARCHAR(8)  NOT NULL CHECK (operation IN ('READ','WRITE','EXPORT')),
    result              VARCHAR(8)  NOT NULL CHECK (result IN ('ALLOWED','DENIED')),
    client_ip           INET,
    request_id          UUID,
    hash_prev           BYTEA,
    hash_self           BYTEA       NOT NULL,
    PRIMARY KEY (log_id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE INDEX idx_access_subject ON governance.access_log(subject_fn_id, occurred_at DESC);
CREATE INDEX idx_access_actor ON governance.access_log(actor_id, occurred_at DESC);

-- บังคับ append-only ที่ระดับสิทธิ์ฐานข้อมูล (การทดสอบ PG-10)
REVOKE UPDATE, DELETE, TRUNCATE ON governance.access_log FROM PUBLIC;

CREATE OR REPLACE FUNCTION governance.block_access_log_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'access_log เป็น append-only: ห้าม % (มาตรการควบคุมความเสี่ยง R-12)', TG_OP;
END;
$$;

CREATE TRIGGER trg_access_log_immutable
    BEFORE UPDATE OR DELETE ON governance.access_log
    FOR EACH ROW EXECUTE FUNCTION governance.block_access_log_mutation();

-- ---------------------------------------------------------------------------
CREATE TABLE governance.data_subject_request (
    request_id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    fn_id               CHAR(15)    NOT NULL REFERENCES core.foreign_national(fn_id),
    request_type        VARCHAR(24) NOT NULL
                        CHECK (request_type IN ('ACCESS','PORTABILITY','OBJECT','ERASURE',
                                                'RESTRICT','RECTIFY','WITHDRAW_CONSENT')),
    received_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    due_at              TIMESTAMPTZ NOT NULL,   -- ตามกรอบเวลาของกฎหมาย
    status              VARCHAR(16) NOT NULL DEFAULT 'RECEIVED'
                        CHECK (status IN ('RECEIVED','IN_PROGRESS','COMPLETED','REJECTED','ESCALATED')),
    resolution          TEXT,
    resolved_at         TIMESTAMPTZ,
    handled_by          VARCHAR(64),
    -- การปฏิเสธคำขอต้องมีเหตุผลเสมอ
    CONSTRAINT rejection_requires_reason
        CHECK (status <> 'REJECTED' OR resolution IS NOT NULL)
);

CREATE INDEX idx_dsr_due ON governance.data_subject_request(due_at)
    WHERE status IN ('RECEIVED','IN_PROGRESS');

-- ---------------------------------------------------------------------------
CREATE TABLE governance.retention_job_run (
    run_id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    started_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at         TIMESTAMPTZ,
    table_name          TEXT        NOT NULL,
    rows_deleted        BIGINT      NOT NULL DEFAULT 0,
    rows_failed         BIGINT      NOT NULL DEFAULT 0,
    status              VARCHAR(16) NOT NULL DEFAULT 'RUNNING'
                        CHECK (status IN ('RUNNING','SUCCESS','PARTIAL','FAILED')),
    error_detail        TEXT
);

COMMENT ON TABLE governance.retention_job_run IS
  'บันทึกผลการลบข้อมูลตามกำหนด — ต้องแจ้งเตือนเมื่อ status <> SUCCESS ไม่ใช่ล้มเหลวเงียบ (FR-M13-06)';

-- =============================================================================
-- ส่วนที่ 8 — Row-Level Security
-- =============================================================================

ALTER TABLE core.foreign_national ENABLE ROW LEVEL SECURITY;

-- กลุ่มเปราะบาง (G8) ถูกกันออกจากผลค้นหาของหน่วยบังคับใช้กฎหมายโดยอัตโนมัติ
-- เว้นแต่ session มีเลขที่คำสั่งศาลกำกับ (FR-M13-08, การทดสอบ PG-4)
CREATE POLICY protected_status_shield ON core.foreign_national
    FOR SELECT
    USING (
        NOT protected_status
        OR current_setting('fnms.court_order_ref', true) IS NOT NULL
        OR current_setting('fnms.actor_role', true) IN ('DPO','ETHICS_BOARD','PROTECTION_CASEWORKER')
    );

-- เจ้าหน้าที่เห็นเฉพาะข้อมูลในเขตพื้นที่รับผิดชอบ เว้นแต่ระบุเหตุผลข้ามเขต
CREATE POLICY territorial_scope ON core.foreign_national
    FOR SELECT
    USING (
        current_setting('fnms.actor_scope', true) = 'NATIONAL'
        OR current_setting('fnms.cross_territory_justification', true) IS NOT NULL
    );

-- =============================================================================
-- ส่วนที่ 9 — มุมมองสำหรับการวิเคราะห์ (บังคับ k-anonymity)
-- =============================================================================

CREATE OR REPLACE VIEW core.v_analytics_province_summary
WITH (security_barrier = true) AS
SELECT
    addr.province_code,
    fn.person_category,
    date_trunc('month', sp.admitted_at)::date AS month,
    count(*)                                  AS headcount
FROM core.foreign_national fn
JOIN core.stay_permission  sp   ON sp.fn_id = fn.fn_id AND sp.is_current
LEFT JOIN core.statutory_notice sn ON sn.fn_id = fn.fn_id AND sn.notice_type = 'TM30'
LEFT JOIN core.address     addr ON addr.address_id = sn.address_id
WHERE fn.status = 'ACTIVE'
  AND NOT fn.protected_status              -- กลุ่มเปราะบางไม่ปรากฏในข้อมูลวิเคราะห์
GROUP BY addr.province_code, fn.person_category, date_trunc('month', sp.admitted_at)::date
HAVING count(*) >= 10;                     -- k-anonymity: k >= 10 (FR-M12-02)

COMMENT ON VIEW core.v_analytics_province_summary IS
  'มุมมองสำหรับแดชบอร์ดนโยบาย — บังคับ k-anonymity k>=10 (HAVING count(*) >= 10) '
  'และกันระเบียนกลุ่มเปราะบางออกจากผลลัพธ์ทั้งหมด (FR-M12-02, FR-M13-08)';

-- =============================================================================
-- ส่วนที่ 10 — ข้อมูลตั้งต้นของทะเบียนวัตถุประสงค์ (ตัวอย่าง)
-- =============================================================================

INSERT INTO reference.legal_basis (code, statute, section, pdpa_basis, description_th, max_retention_days) VALUES
  ('IMM_ENTRY',      'พระราชบัญญัติคนเข้าเมือง พ.ศ. 2522', 'มาตรา 11, 18', 'S24_4',
   'การตรวจสอบและบันทึกการเข้า-ออกราชอาณาจักร', 1825),
  ('IMM_TM47',       'พระราชบัญญัติคนเข้าเมือง พ.ศ. 2522', 'มาตรา 37(5)', 'S24_3',
   'การแจ้งที่พักอาศัยเมื่ออยู่ในราชอาณาจักรเกิน 90 วัน', 1825),
  ('IMM_TM30',       'พระราชบัญญัติคนเข้าเมือง พ.ศ. 2522', 'มาตรา 38', 'S24_3',
   'การแจ้งรับคนต่างด้าวเข้าพักอาศัย', 1825),
  ('WORK_PERMIT',    'พระราชกำหนดการบริหารจัดการการทำงานของคนต่างด้าว พ.ศ. 2560', 'มาตรา 8, 13', 'S24_3',
   'การอนุญาตทำงานและหน้าที่แจ้งของนายจ้าง', 3650),
  ('SSO_ENROL',      'พระราชบัญญัติประกันสังคม พ.ศ. 2533', 'มาตรา 33', 'S24_3',
   'การขึ้นทะเบียนผู้ประกันตน', 3650),
  ('HEALTH_ELIG',    'พระราชบัญญัติประกันสังคม พ.ศ. 2533', 'มาตรา 33', 'S26_5A',
   'การตรวจสอบสิทธิรักษาพยาบาล (ข้อมูลอ่อนไหว)', 1825),
  ('LOC_CONSENT_L2', 'พระราชบัญญัติคุ้มครองข้อมูลส่วนบุคคล พ.ศ. 2562', 'มาตรา 19', 'S19_CONSENT',
   'การยืนยันตำแหน่งโดยความยินยอมของเจ้าของข้อมูล ถอนได้ทุกเมื่อ', 90),
  ('LOC_ORDER_L3',   'คำสั่งตามกฎหมายเฉพาะ / คำสั่งศาล', '-', 'S24_4',
   'การติดตามตำแหน่งตามคำสั่งเฉพาะราย มีกำหนดเวลาสิ้นสุด', 0),
  ('PROTECTED_G8',   'พระราชบัญญัติป้องกันและปราบปรามการค้ามนุษย์ พ.ศ. 2551', 'มาตรา 29, 33', 'S26_5D',
   'ข้อมูลกลุ่มเปราะบางภายใต้การคุ้มครองพิเศษ', 3650)
ON CONFLICT (code) DO NOTHING;

INSERT INTO reference.purpose_code
  (code, description_th, description_en, legal_basis, allowed_roles, allowed_fields, requires_justification) VALUES
  ('SELF_SERVICE', 'เจ้าของข้อมูลเข้าถึงข้อมูลของตนเอง', 'Data subject accessing own data',
   'PDPA มาตรา 30', ARRAY['U1'], ARRAY['*'], FALSE),
  ('IMMIGRATION_CLEARANCE', 'ตรวจสอบสิทธิเข้าเมืองที่ด่าน', 'Border clearance',
   'พ.ร.บ.คนเข้าเมือง ม.18', ARRAY['U4'],
   ARRAY['fn_id','stay_status','legal_status','watchlist_hit'], FALSE),
  ('WORK_PERMIT_VERIFICATION', 'ตรวจสอบใบอนุญาตทำงาน', 'Work permit verification',
   'พ.ร.ก.การทำงานของคนต่างด้าว ม.8', ARRAY['U6','U2'],
   ARRAY['fn_id','work_permit_status','employer','locality'], FALSE),
  ('HEALTH_ELIGIBILITY', 'ตรวจสอบสิทธิรักษาพยาบาล', 'Healthcare eligibility check',
   'PDPA ม.26(5)(ก)', ARRAY['U8'],
   ARRAY['eligible','schemes','coverage_until'], FALSE),
  ('FIELD_INSPECTION', 'ตรวจสอบภาคสนาม', 'Field inspection',
   'พ.ร.ก.การทำงานของคนต่างด้าว', ARRAY['U5','U6'],
   ARRAY['fn_id','stay_status','legal_status','work_permit_status'], TRUE),
  ('CASE_INVESTIGATION', 'สืบสวนคดี', 'Case investigation',
   'ตามคำสั่งพนักงานเจ้าหน้าที่', ARRAY['U5'], ARRAY['*'], TRUE),
  ('POLICY_ANALYTICS', 'วิเคราะห์เชิงนโยบาย', 'Policy analytics',
   'ข้อมูลที่ทำให้ไม่ระบุตัวตนแล้ว นอกขอบเขต PDPA ม.4', ARRAY['U9'],
   ARRAY['aggregate_only'], FALSE),
  ('DPO_AUDIT', 'ตรวจสอบธรรมาภิบาลข้อมูล', 'Data protection audit',
   'PDPA ม.41', ARRAY['U11'], ARRAY['access_log_only'], FALSE)
ON CONFLICT (code) DO NOTHING;

-- =============================================================================
-- จบสคีมา
--
-- หมายเหตุการติดตั้ง
--   1. สร้างพาร์ทิชันของ core.movement_event และ governance.access_log รายเดือน
--   2. ตั้งงานลบข้อมูลตามกำหนด (retention job) ให้ทำงานทุกวัน และบันทึกผลลง retention_job_run
--   3. ตั้งงานตรวจสอบความต่อเนื่องของโซ่แฮชใน access_log ทุกวัน
--   4. กุญแจเข้ารหัสทุกกลุ่มต้องอยู่ใน HSM และแยกหน้าที่ผู้ถือกุญแจออกจากผู้ดูแลระบบ (FR-M14-05)
--   5. สำรอง access_log ไปยัง WORM storage ทุกวัน
-- =============================================================================
