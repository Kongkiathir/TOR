# วิธีทดสอบสคีมาฐานข้อมูลและข้อบังคับทางกฎหมาย

ไฟล์ในไดเรกทอรีนี้

| ไฟล์ | คำอธิบาย |
|---|---|
| [`schema.sql`](schema.sql) | สคีมาฐานข้อมูล PostgreSQL 16+ — 20 ตาราง, 42 CHECK constraint |
| [`test_safeguards.sql`](test_safeguards.sql) | ชุดทดสอบ 23 กรณี พิสูจน์ว่า **สิ่งที่ห้ามทำนั้นทำไม่ได้จริง** |

---

## เหตุผลที่ต้องทดสอบข้อบังคับทางกฎหมายที่ระดับฐานข้อมูล

ข้อจำกัดทางกฎหมายที่บังคับใช้เฉพาะในโค้ดแอปพลิเคชันสามารถถูกข้ามได้ด้วย
การเข้าถึงฐานข้อมูลโดยตรง สคริปต์นำเข้าข้อมูล หรือการแก้ไขโค้ดในภายหลัง

สคีมานี้จึงบังคับข้อจำกัดสำคัญด้วย **CHECK constraint และ trigger ในระดับฐานข้อมูล**
ทำให้ละเมิดไม่ได้ไม่ว่าจะเข้าถึงผ่านทางใด — สอดคล้องกับหลักการ AC-5
ใน [`../../docs/20-acceptance.md`](../../docs/20-acceptance.md)

ข้อบังคับที่สำคัญที่สุด 3 ข้อ

| ข้อบังคับ | บังคับด้วย | กรณีทดสอบ |
|---|---|---|
| **การติดตามตำแหน่งระดับ L3 ต้องมีเลขที่คำสั่ง** | `CONSTRAINT l3_requires_court_order` | PG-2a ถึง PG-2g |
| **คะแนนความเสี่ยงต้องมีคำอธิบาย** | `explanation JSONB NOT NULL` + `CONSTRAINT explanation_not_empty` | PG-9a ถึง PG-9d |
| **บันทึกการเข้าถึงแก้ไขหรือลบไม่ได้** | `TRIGGER trg_access_log_immutable` + `REVOKE UPDATE, DELETE` | PG-10a ถึง PG-10c |

---

## วิธีรัน

### 1. เตรียมฐานข้อมูลชั่วคราว

```bash
export PGDATA=/var/tmp/fnms-pg
export PATH=/usr/lib/postgresql/16/bin:$PATH

rm -rf "$PGDATA" && mkdir -p "$PGDATA"
chown postgres:postgres "$PGDATA" && chmod 700 "$PGDATA"

su postgres -c "initdb -D $PGDATA -A trust -U postgres"
su postgres -c "pg_ctl -D $PGDATA -o '-k /var/tmp -p 55432 -c listen_addresses=' -l /var/tmp/fnms-pg.log start"
```

### 2. ติดตั้งสคีมา

```bash
su postgres -c "psql -h /var/tmp -p 55432 -U postgres -c 'CREATE DATABASE fnms;'"
su postgres -c "psql -h /var/tmp -p 55432 -U postgres -d fnms -v ON_ERROR_STOP=1 -f spec/db/schema.sql"
```

### 3. รันชุดทดสอบข้อบังคับ

```bash
su postgres -c "psql -h /var/tmp -p 55432 -U postgres -d fnms -v ON_ERROR_STOP=1 -f spec/db/test_safeguards.sql"
echo "exit code: $?"   # ต้องเป็น 0
```

### 4. เก็บกวาด

```bash
su postgres -c "pg_ctl -D $PGDATA stop"
rm -rf "$PGDATA"
```

---

## ผลลัพธ์ที่คาดหวัง

```
 ทดสอบทั้งหมด | ผ่าน | ไม่ผ่าน
------------+-----+-------
         23 |  23 |     0
```

**หากมีกรณีใดไม่ผ่าน ห้ามตรวจรับระบบ** ตาม [`../../docs/20-acceptance.md`](../../docs/20-acceptance.md) §20.1 หลักการ AC-4

---

## หมายเหตุสำหรับการติดตั้งจริง

สคีมานี้เป็น **โครงร่างอ้างอิง (reference schema)** ที่พิสูจน์ว่าข้อกำหนดทางกฎหมายบังคับใช้ได้จริง
ผู้รับจ้างต้องขยายให้ครบตามการออกแบบจริง โดยต้องคงข้อบังคับต่อไปนี้ไว้ทั้งหมด

1. สร้างพาร์ทิชันของ `core.movement_event` และ `governance.access_log` รายเดือน
2. ตั้งงานลบข้อมูลตามกำหนดให้ทำงานทุกวัน และบันทึกผลลง `governance.retention_job_run`
   **พร้อมแจ้งเตือนเมื่อล้มเหลว ไม่ใช่ล้มเหลวเงียบ**
3. ตั้งงานตรวจสอบความต่อเนื่องของโซ่แฮชใน `access_log` ทุกวัน
4. กุญแจเข้ารหัสทุกกลุ่มต้องอยู่ใน HSM และ**แยกหน้าที่ผู้ถือกุญแจออกจากผู้ดูแลระบบ**
5. สำรอง `access_log` ไปยัง WORM storage ทุกวัน
6. ตั้งค่า session variable `fnms.actor_role`, `fnms.actor_scope`, `fnms.court_order_ref`
   และ `fnms.cross_territory_justification` ที่ชั้นแอปพลิเคชัน เพื่อให้ Row-Level Security ทำงาน
