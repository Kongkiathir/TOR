#!/usr/bin/env python3
"""ตรวจสอบทะเบียนกฎการแจ้งเตือนตามกฎการตรวจสอบที่กำหนดไว้ในไฟล์เอง

ใช้: python3 tools/validate_alert_rules.py
"""
import os
import sys

try:
    import yaml
except ImportError:
    sys.exit("ต้องติดตั้ง PyYAML ก่อน: pip install pyyaml")

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATH = os.path.join(BASE, "spec", "alerts", "alert-rules.yaml")

EXPECTED_RULE_COUNT = 24
ENFORCEMENT_TYPES = {"ENFORCEMENT", "PROTECTION"}


def main():
    with open(PATH, encoding="utf-8") as fh:
        doc = yaml.safe_load(fh)

    rules = doc.get("rules", [])
    errors = []

    if len(rules) != EXPECTED_RULE_COUNT:
        errors.append(f"จำนวนกฎ {len(rules)} ไม่ตรงกับที่เอกสารระบุ ({EXPECTED_RULE_COUNT})")

    seen_ids = set()
    for r in rules:
        rid = r.get("id", "<ไม่มี id>")

        if rid in seen_ids:
            errors.append(f"{rid}: รหัสซ้ำ")
        seen_ids.add(rid)

        # กฎทุกข้อต้องมีฐานอำนาจหรือเหตุผลเชิงบริการ
        if not (r.get("legalBasis") or r.get("serviceRationale")):
            errors.append(f"{rid}: ไม่มี legalBasis และไม่มี serviceRationale")

        # กฎเชิงบังคับใช้กฎหมายต้องมีเจ้าหน้าที่อนุมัติ
        if r.get("type") in ENFORCEMENT_TYPES and not r.get("requiresOfficerApproval"):
            errors.append(f"{rid}: type={r.get('type')} แต่ไม่ได้กำหนด requiresOfficerApproval")

        # ทุกกฎต้องนำไปสู่การกระทำได้
        if not r.get("actionable"):
            errors.append(f"{rid}: ไม่ได้กำหนด actionable = true")

        for field in ("group", "name", "trigger", "audience", "severity", "channels"):
            if field not in r:
                errors.append(f"{rid}: ขาดฟิลด์บังคับ '{field}'")

        sev = r.get("severity")
        if sev not in {"LOW", "MEDIUM", "HIGH", "CRITICAL"}:
            errors.append(f"{rid}: severity '{sev}' ไม่ถูกต้อง")

    print("=" * 70)
    print("  ตรวจสอบทะเบียนกฎการแจ้งเตือน FNMS")
    print("=" * 70)
    print(f"  จำนวนกฎทั้งหมด        : {len(rules)}")
    by_group = {}
    for r in rules:
        by_group[r.get("group")] = by_group.get(r.get("group"), 0) + 1
    for g, n in sorted(by_group.items()):
        print(f"    - {g:<12}: {n} กฎ")
    n_enf = sum(1 for r in rules if r.get("type") in ENFORCEMENT_TYPES)
    print(f"  กฎที่ต้องมีเจ้าหน้าที่อนุมัติ : {n_enf}")
    print("=" * 70)

    if errors:
        print(f"\nพบข้อผิดพลาด {len(errors)} รายการ:")
        for e in errors:
            print("  - " + e)
        return 1

    print("\nทะเบียนกฎถูกต้องครบถ้วนตามเกณฑ์การตรวจสอบทั้งหมด\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
