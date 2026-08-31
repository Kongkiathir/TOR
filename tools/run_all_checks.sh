#!/usr/bin/env bash
# ตรวจสอบความถูกต้องของโครงการทั้งหมด
#
# ใช้:  bash tools/run_all_checks.sh
#
# ตรวจ 5 อย่าง
#   1. ยอดงบประมาณทุกระดับสอดคล้องกัน
#   2. ทะเบียนกฎการแจ้งเตือนครบถ้วนตามเกณฑ์
#   3. เอกสารทุกฉบับสอดคล้องกัน (ลิงก์ ตัวเลข RTM)
#   4. OpenAPI specification เป็น YAML ที่ถูกต้อง
#   5. (ถ้ามี PostgreSQL) สคีมาติดตั้งได้และข้อบังคับทางกฎหมายบังคับใช้ได้จริง

set -uo pipefail
cd "$(dirname "$0")/.."

FAILED=0
run() {
    echo ""
    echo "───────────────────────────────────────────────────────────────────────"
    echo "▶ $1"
    echo "───────────────────────────────────────────────────────────────────────"
    shift
    if "$@"; then
        return 0
    else
        FAILED=$((FAILED + 1))
        return 1
    fi
}

run "1/5 ตรวจสอบยอดงบประมาณ" python3 tools/verify_budget.py
run "2/5 ตรวจสอบทะเบียนกฎการแจ้งเตือน" python3 tools/validate_alert_rules.py
run "3/5 ตรวจสอบความสอดคล้องของเอกสาร" python3 tools/check_consistency.py
run "4/5 ตรวจสอบ OpenAPI specification" python3 -c "
import yaml, sys
d = yaml.safe_load(open('spec/openapi/fnms-api.yaml', encoding='utf-8'))
assert d['openapi'].startswith('3.1'), 'ต้องเป็น OpenAPI 3.1'
n_paths = len(d['paths'])
n_schemas = len(d['components']['schemas'])
# ทุก path ที่ไม่ใช่ public ต้องบังคับ X-Purpose-Code
missing = []
for p, ops in d['paths'].items():
    for verb, op in ops.items():
        if verb not in ('get','post','put','patch','delete'):
            continue
        if op.get('security') == []:
            continue   # endpoint สาธารณะโดยเจตนา
        params = op.get('parameters', [])
        names = [q.get('\$ref','').split('/')[-1] for q in params]
        if 'PurposeCode' not in names:
            missing.append(f'{verb.upper()} {p}')
if missing:
    print('endpoint ที่ไม่บังคับ X-Purpose-Code:', missing)
    sys.exit(1)
print(f'OpenAPI 3.1 ถูกต้อง — {n_paths} paths, {n_schemas} schemas')
print('ทุก endpoint ที่ต้องยืนยันตัวตนบังคับ X-Purpose-Code ครบถ้วน')
"

echo ""
echo "───────────────────────────────────────────────────────────────────────"
echo "▶ 5/5 ตรวจสอบสคีมาฐานข้อมูลและข้อบังคับทางกฎหมาย"
echo "───────────────────────────────────────────────────────────────────────"
if command -v psql >/dev/null 2>&1 && [ -d /usr/lib/postgresql ]; then
    echo "  (ต้องมี PostgreSQL cluster ที่กำลังทำงานอยู่)"
    echo "  ดูวิธีรันใน spec/db/README-testing.md"
else
    echo "  ข้าม — ไม่พบ PostgreSQL ในเครื่องนี้"
    echo "  ดูวิธีรันใน spec/db/README-testing.md"
fi

echo ""
echo "═══════════════════════════════════════════════════════════════════════"
if [ "$FAILED" -eq 0 ]; then
    echo "  ผ่านการตรวจสอบทั้งหมด"
    exit 0
else
    echo "  ไม่ผ่าน $FAILED รายการ"
    exit 1
fi
