# แผนภาพระบบ FNMS

> แผนภาพในรูปแบบ Mermaid — แสดงผลได้ใน GitHub, VS Code และเครื่องมือที่รองรับ

---

## 1. บริบทของระบบ (System Context)

```mermaid
graph TB
    subgraph ผู้ใช้งาน
        FN["ชาวต่างชาติ<br/>5 ล้านคน"]
        EMP["นายจ้าง<br/>220,000 ราย"]
        ACC["ผู้ให้ที่พัก<br/>400,000 ราย"]
        OFF["เจ้าหน้าที่รัฐ<br/>21,000 คน"]
        POL["ผู้กำหนดนโยบาย<br/>5 กระทรวง"]
    end

    FNMS["<b>FNMS</b><br/>ระบบติดตาม แจ้งเตือน<br/>และบริหารจัดการชาวต่างชาติ<br/>16 โมดูล"]

    subgraph ระบบภายนอก
        IMM["สำนักงานตรวจคนเข้าเมือง<br/>TDAC / ด่าน / ABIS / ตม.30-47"]
        DOE["กรมการจัดหางาน<br/>e-Work Permit / โควตา"]
        SSO["สำนักงานประกันสังคม<br/>ม.33 / กองทุนเงินทดแทน"]
        DOPA["กรมการปกครอง<br/>ทะเบียนราษฎร / ThaID"]
        MFA["กระทรวงการต่างประเทศ<br/>e-Visa"]
        MOPH["กระทรวงสาธารณสุข<br/>ตรวจสอบสิทธิ / เฝ้าระวังโรค"]
        OTH["หน่วยงานอื่น<br/>DBD / ตร. / ปปง. / สรรพากร"]
    end

    FN <--> FNMS
    EMP <--> FNMS
    ACC <--> FNMS
    OFF <--> FNMS
    POL <--> FNMS

    FNMS <-->|GDX / mTLS| IMM
    FNMS <-->|GDX / mTLS| DOE
    FNMS <-->|GDX| SSO
    FNMS <-->|GDX| DOPA
    FNMS <-->|GDX| MFA
    FNMS -->|eligibility only| MOPH
    FNMS <-->|GDX| OTH

    style FNMS fill:#1e4d8c,color:#fff,stroke-width:3px
```

---

## 2. วงจรชีวิตการพำนักและโมดูลที่เกี่ยวข้อง

```mermaid
graph LR
    A["1. ก่อนเดินทาง<br/>Pre-Arrival"] --> B["2. เข้าเมือง<br/>Arrival"]
    B --> C["3. ระหว่างพำนัก<br/>Stay"]
    C --> D["4. เปลี่ยนแปลง<br/>Change"]
    D --> C
    C --> E["5. ต่ออายุ<br/>Renewal"]
    E --> C
    C --> F["6. ออกนอกราชอาณาจักร<br/>Departure"]

    A -.-> M02["M02 Pre-Arrival"]
    B -.-> M03["M03 Border"]
    C -.-> M04["M04 Stay & Notify"]
    C -.-> M05["M05 Work"]
    C -.-> M06["M06 Protection"]
    D -.-> M05
    E -.-> M08["M08 Documents"]
    F -.-> M03

    style A fill:#e8f0fe
    style B fill:#e8f0fe
    style C fill:#d4edda
    style D fill:#e8f0fe
    style E fill:#e8f0fe
    style F fill:#e8f0fe
```

---

## 3. การไหลของเหตุการณ์ — การแจ้ง 90 วันอัตโนมัติ

```mermaid
sequenceDiagram
    participant B as ระบบด่าน (ตม.)
    participant M03 as M03 Border
    participant M04 as M04 Stay
    participant M10 as M10 Alert
    participant U as ชาวต่างชาติ
    participant M16 as M16 API Hub
    participant M13 as M13 Governance

    B->>M03: เหตุการณ์เข้าราชอาณาจักร
    M03->>M04: ArrivalRecorded
    M04->>M04: คำนวณวันครบกำหนดแจ้ง 90 วัน

    Note over M04,M10: T-15 วัน
    M04->>M10: NinetyDayDue
    M10->>U: แจ้งเตือน (ภาษาของผู้ใช้)

    Note over M04,M10: T-7 วัน และ T-1 วัน
    M04->>M10: NinetyDayDue (ซ้ำ)
    M10->>U: Push แล้ว SMS

    U->>M04: กดยืนยันที่อยู่เดิม (< 30 วินาที)
    M04->>M04: ออก Verifiable Credential
    M04->>M16: ส่งข้อมูลการแจ้ง
    M16->>B: บันทึกในระบบ ตม. (system of record)
    B-->>M16: ยืนยันผลสำเร็จ
    M16-->>U: แสดงหลักฐานการแจ้ง
    M04->>M13: บันทึกลง audit log

    Note over M04: กรณีไม่ยืนยันภายในกำหนด
    M04->>M04: OverstayRiskFlagged<br/>(ไม่ใช่ความผิด — เป็นสถานะเสี่ยง)
    M04->>M10: แจ้งเตือนครั้งสุดท้าย
    M04->>M04: เข้าคิวติดตามโดยเจ้าหน้าที่<br/>ระบบไม่ออกคำสั่งอัตโนมัติ
```

---

## 4. สถาปัตยกรรมการยืนยันตำแหน่ง 4 ระดับ

```mermaid
graph TD
    START["ชาวต่างชาติเข้าสู่ระบบ"] --> L0["<b>L0 — ค่าตั้งต้นของทุกคน</b><br/>ทราบเพียงที่อยู่ที่แจ้งไว้<br/>ฐานอำนาจ: พ.ร.บ.คนเข้าเมือง ม.37(5), ม.38"]

    L0 --> Q1{"มีใบอนุญาตทำงาน<br/>ที่ระบุท้องที่?"}
    Q1 -->|ใช่| L1["<b>L1</b><br/>ทราบพิกัด<b>สถานประกอบการ</b><br/>ไม่ใช่พิกัดบุคคล<br/>ฐานอำนาจ: พ.ร.ก.การทำงานฯ ม.8"]
    Q1 -->|ไม่| L0

    L0 --> Q2{"ผู้ใช้<b>สมัครใจ</b><br/>ให้ความยินยอม?"}
    L1 --> Q2
    Q2 -->|ใช่ + ถอนได้ทุกเมื่อ| L2["<b>L2</b><br/>พิกัด ณ ขณะที่ผู้ใช้กดยืนยันเอง<br/>เก็บ 90 วันแล้วลบ<br/>ฐานอำนาจ: PDPA ม.19"]
    Q2 -->|ไม่| L0

    L0 --> Q3{"มี<b>คำสั่งศาล</b>หรือ<br/>คำสั่งตามกฎหมายเฉพาะ?"}
    L1 --> Q3
    L2 --> Q3
    Q3 -->|"ใช่ + มีเลขที่คำสั่ง<br/>+ หน่วยงานผู้ออก<br/>+ ผู้อนุมัติ<br/>+ วันหมดอายุ"| L3["<b>L3</b><br/>ติดตามตามคำสั่งเฉพาะราย<br/>ลบอัตโนมัติเมื่อหมดอายุ<br/>แจ้ง DPO ทันที"]
    Q3 -->|ไม่ครบ| REJ["<b>ระบบปฏิเสธ</b><br/>บังคับด้วย CHECK constraint<br/>ในระดับฐานข้อมูล"]

    L2 -.->|ถอนความยินยอม| L0
    L3 -.->|คำสั่งหมดอายุ| L0

    style L0 fill:#d4edda
    style L1 fill:#fff3cd
    style L2 fill:#fff3cd
    style L3 fill:#f8d7da
    style REJ fill:#dc3545,color:#fff
```

---

## 5. การยื่นครั้งเดียวกระจายต่อ (Once-Only Principle)

```mermaid
graph TB
    E["นายจ้างยื่นคำขอ<br/><b>1 ครั้ง</b>"] --> P["M05 Work Authorization"]
    P --> DBD["ดึงข้อมูลนิติบุคคล<br/>จากกรมพัฒนาธุรกิจการค้า<br/><i>ไม่ต้องแนบหนังสือรับรอง</i>"]
    DBD --> CHK["ตรวจสอบโควตาและ<br/>สัดส่วนลูกจ้างทันที"]
    CHK --> HUB["M16 API Hub<br/>กระจายผ่าน GDX"]

    HUB --> A1["กรมการจัดหางาน<br/>e-Work Permit"]
    HUB --> A2["สำนักงานตรวจคนเข้าเมือง<br/>การตรวจลงตรา"]
    HUB --> A3["<b>สำนักงานประกันสังคม</b><br/>ขึ้นทะเบียนผู้ประกันตน<br/><i>อัตโนมัติ</i>"]

    A3 --> GAP["<b>ปิดช่องว่างความคุ้มครอง<br/>~2.2 ล้านคน</b><br/>วัตถุประสงค์ O4"]

    A1 --> VC["ออก Verifiable Credential<br/>ให้นายจ้างและลูกจ้าง"]
    A2 --> VC
    A3 --> VC
    VC --> W["แจ้งลูกจ้างในภาษาของตนเอง<br/>พร้อมสรุปสิทธิและหน้าที่"]

    style E fill:#e8f0fe
    style GAP fill:#d4edda,stroke-width:3px
    style A3 fill:#d4edda
```

---

## 6. ลำดับการเชื่อมโยงระบบภายนอก 6 คลื่น

```mermaid
gantt
    title ลำดับการเชื่อมโยง 21 ระบบ (เดือนที่ 1–36)
    dateFormat X
    axisFormat เดือน %s

    section คลื่น 1
    ThaID / DBD / GDCC                :w1, 7, 6

    section คลื่น 2
    e-Work Permit / โควตา / ประกันสังคม  :w2, 10, 7

    section คลื่น 3
    TDAC / ด่าน / ตม.30-47 / e-Visa     :w3, 13, 8

    section คลื่น 4
    ABIS / ทะเบียนราษฎร / HIS          :w4, 18, 9

    section คลื่น 5
    หมายจับ / ปปง. / โรคติดต่อ / ภาษี    :w5, 22, 9

    section คลื่น 6
    Open API เอกชน (PMS / HR)          :w6, 24, 10
```

---

## 7. ชั้นการควบคุมความเป็นส่วนตัว

```mermaid
graph TD
    REQ["คำขอเข้าถึงข้อมูล"] --> C1{"มี X-Purpose-Code?"}
    C1 -->|ไม่มี| D1["<b>ปฏิเสธ 403</b><br/>+ บันทึก audit log"]
    C1 -->|มี| C2{"purpose นี้อนุญาต<br/>สำหรับบทบาทนี้?"}
    C2 -->|ไม่| D1
    C2 -->|ใช่| C3{"ต้องระบุเหตุผล<br/>และระบุครบ?"}
    C3 -->|ไม่ครบ| D1
    C3 -->|ครบ| C4{"ระเบียนมี<br/>protected_status?"}
    C4 -->|"ใช่ + ไม่มีคำสั่งศาล"| D2["<b>ปฏิเสธ 451</b><br/>+ แจ้ง DPO ทันที"]
    C4 -->|ไม่ / มีคำสั่ง| C5{"อยู่ในเขตพื้นที่<br/>รับผิดชอบ?"}
    C5 -->|"ไม่ + ไม่มีเหตุผล"| D1
    C5 -->|ใช่| F["<b>กรองฟิลด์ตาม purpose</b><br/>Field-Level Authorization"]
    F --> DEC["ถอดรหัสเฉพาะฟิลด์ที่อนุญาต<br/>ด้วยกุญแจกลุ่มที่ตรงกัน"]
    DEC --> LOG["บันทึก audit log<br/>append-only + hash chain"]
    LOG --> RESP["ส่งข้อมูลกลับ<br/>+ dataFreshness"]
    LOG --> SUBJ["ปรากฏใน<br/><b>ใครดูข้อมูลฉันบ้าง</b><br/>ของเจ้าของข้อมูล"]

    style D1 fill:#f8d7da
    style D2 fill:#dc3545,color:#fff
    style SUBJ fill:#d4edda
```

---

## 8. โครงสร้างการกำกับดูแล

```mermaid
graph TD
    POLICY["<b>คณะกรรมการบริหารจัดการชาวต่างชาติแห่งชาติ</b><br/>ประธาน: รองนายกรัฐมนตรี<br/>ประชุมรายไตรมาส"]

    POLICY --> LEGAL["คณะอนุกรรมการ<br/>ด้านกฎหมายและธรรมาภิบาลข้อมูล"]
    POLICY --> STEER["<b>คณะกรรมการกำกับโครงการ</b><br/>ประธาน: ปลัดกระทรวง<br/>ประชุมรายเดือน"]
    POLICY --> ETHICS["<b>คณะกรรมการจริยธรรมข้อมูล<br/>และการคุ้มครองสิทธิ</b><br/><i>เป็นอิสระจากสายบังคับบัญชา</i><br/>ประธาน: ผู้ทรงคุณวุฒิภายนอก"]

    STEER --> PMO["<b>สำนักงานบริหารโครงการ (PMO)</b><br/>ประชุมรายสัปดาห์"]

    PMO --> T1["ทีมสถาปัตยกรรม<br/>และความปลอดภัย"]
    PMO --> T2["ทีมพัฒนาซอฟต์แวร์<br/>5 squad"]
    PMO --> T3["ทีมบูรณาการ<br/>และข้อมูล"]
    PMO --> T4["ทีมภาคสนาม<br/>และการเปลี่ยนผ่าน"]
    PMO --> T5["ทีมติดตาม<br/>และประเมินผล"]

    DPO["<b>DPO</b>"] -.->|"รายงานตรง<br/>ไม่ผ่าน PMO"| ETHICS
    PMO -.-> DPO

    ETHICS -.->|"<b>มีอำนาจสั่งระงับ<br/>ฟีเจอร์หรือโมเดลได้ทันที</b>"| T2

    style ETHICS fill:#fff3cd,stroke-width:3px
    style DPO fill:#fff3cd
    style POLICY fill:#1e4d8c,color:#fff
```
